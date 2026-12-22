// Adapted from SimpView v2026-12-06.848bd89, ImagePreloadCache.swift.
// Copyright (c) J.D. Purcell. See LICENSE.txt.
// File-only URLs, one foreground request per window, limited decode concurrency
// and a shared decoded-pixel budget for all windows.
import CoreGraphics
import Foundation
import Darwin

actor ImagePreloadCache {
    struct FileVersion: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let modified: timespec
        let changed: timespec

        init?(_ url: URL) {
            var info = stat()
            let result = url.withUnsafeFileSystemRepresentation { path in
                path.map { stat($0, &info) } ?? -1
            }
            guard result == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            modified = info.st_mtimespec
            changed = info.st_ctimespec
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.device == rhs.device && lhs.inode == rhs.inode && lhs.size == rhs.size
                && lhs.modified.tv_sec == rhs.modified.tv_sec && lhs.modified.tv_nsec == rhs.modified.tv_nsec
                && lhs.changed.tv_sec == rhs.changed.tv_sec && lhs.changed.tv_nsec == rhs.changed.tv_nsec
        }
    }

    // Share only recently displayed, downsampled stills. No thumbnails are written to disk.
    private final class Recent: Sendable {
        let version: FileVersion
        let image: ViewerImage
        init(_ version: FileVersion, _ image: ViewerImage) {
            self.version = version
            self.image = image
        }
    }

    // At the default Retina window size a 3:2 preview is about 14 MiB.
    // Leave room for the visible strip plus the two extra rows on each side.
    private static let budget = min(256 * 1024 * 1024, Int(ProcessInfo.processInfo.physicalMemory / 50))
    private static let recentBudget = min(64 * 1024 * 1024, budget / 4)
    private final class RecentCache: NSCache<NSString, Recent>, @unchecked Sendable {}
    private static let recent: RecentCache = {
        let cache = RecentCache()
        cache.countLimit = 4
        cache.totalCostLimit = recentBudget
        return cache
    }()

    private func recentKey(_ url: URL, _ mode: ImageDecodeMode) -> NSString {
        "\(mode):\(previewLimit):\(url.path)" as NSString
    }

    private final class Load {
        let version: FileVersion
        var job: DecodeJob?
        var task: Task<ViewerImage?, Never>?

        init(version: FileVersion) { self.version = version }
    }

    // The window ID scopes eviction to one window. NSCache is thread-safe;
    // completed tasks are released so memory pressure can reclaim their pixels.
    private final class PixelCache: NSCache<NSString, ViewerImage>, @unchecked Sendable {}
    private static let decoded: PixelCache = {
        let cache = PixelCache()
        cache.totalCostLimit = budget - recentBudget
        return cache
    }()
    private nonisolated let windowID = UUID().uuidString
    private var previewLimit: Int
    init(previewLimit: Int = 2368) { self.previewLimit = previewLimit }

    private var loads: [URL: Load] = [:]
    private var currentURL: URL?
    private var decodeMode: ImageDecodeMode?
    private var retired = false

    // The Finder can deliver the path before the window exists. Start just that file,
    // sharing the in-flight job with the normal, version-checked foreground request.
    nonisolated static func preparing(_ url: URL, hdr: Bool, limit: Int = 2368) -> ImagePreloadCache {
        let cache = ImagePreloadCache(previewLimit: limit)
        if url.isFileURL, !url.hasDirectoryPath, !url.pathExtension.isEmpty {
            Task.detached(priority: .userInitiated) {
                guard ImageListing.supports(url) else { return }
                await cache.prepare(url, mode: hdr ? .hdr : .standard)
            }
        }
        return cache
    }

    private func prepare(_ url: URL, mode: ImageDecodeMode) {
        guard !retired, currentURL == nil, let version = FileVersion(url) else { return }
        setDecodeMode(mode)
        _ = load(url, version: version, mode: mode, priority: .veryHigh)
    }

    nonisolated private func key(_ url: URL, _ mode: ImageDecodeMode) -> NSString {
        "\(windowID):\(mode):\(url.path)" as NSString
    }

    nonisolated func isCached(_ url: URL, mode: ImageDecodeMode) -> Bool {
        Self.decoded.object(forKey: key(url, mode)) != nil
    }

    func image(
        at url: URL,
        mode: ImageDecodeMode,
        limit: Int,
        neighbors: [URL]
    ) async -> (image: ViewerImage, version: FileVersion)? {
        guard !Task.isCancelled, !retired else { return nil }
        // Finder may have started a larger decode before the first window was
        // sized. Reuse that one photo, but size all neighbors for the real window.
        if limit != previewLimit {
            if currentURL != nil || limit > previewLimit { evict(Array(loads.keys)) }
            previewLimit = limit
        }
        setDecodeMode(mode)
        currentURL = url
        // Cancel stale work before waiting on file metadata or a foreground decode.
        retain(url, neighbors: neighbors[...])
        loads[url]?.job?.queuePriority = .veryHigh

        // Recheck the version after decoding in case an editor replaced the file.
        // Do not loop indefinitely on constantly changing files.
        for _ in 0..<2 {
            guard let version = FileVersion(url), !Task.isCancelled,
                  decodeMode == mode, currentURL == url else {
                return nil
            }

            let image = await load(
                url,
                version: version,
                mode: mode,
                priority: .veryHigh
            ).value
            guard !Task.isCancelled, decodeMode == mode, currentURL == url else {
                return nil
            }

            if FileVersion(url) == version {
                if let image, image.isPreview {
                    let cost = image.cgImage.bytesPerRow * image.cgImage.height
                    if cost <= Self.recentBudget {
                        Self.recent.setObject(Recent(version, image), forKey: recentKey(url, mode), cost: cost)
                    }
                }
                return image.map { ($0, version) }
            }
        }

        return nil
    }

    // Never apply a different revision of a file to an existing crop or selection.
    // The full-resolution result belongs to the current window, outside the preview cache.
    func original(at url: URL, cameraRAW: Bool = false) async -> ViewerImage? {
        guard currentURL == url, let load = loads[url], let mode = decodeMode,
              FileVersion(url) == load.version, !Task.isCancelled else { return nil }
        let job = DecodeJob(url: url, mode: mode, limit: nil)
        job.queuePriority = .veryHigh
        let result = await withTaskCancellationHandler(operation: {
            await job.run(cameraRAW: cameraRAW)
        }, onCancel: {
            job.cancel()
        })
        guard !Task.isCancelled, loads[url] === load, currentURL == url,
              FileVersion(url) == load.version else { return nil }
        return result
    }

    // Estimate the cost of similar photos from the decoded pixels, not file size.
    // Reserve space for the displayed image, but allow one large neighbor to
    // replace it in NSCache while the view continues to hold the displayed image.
    nonisolated static func neighborLimit(pixelCost: Int, budget: Int) -> Int {
        guard pixelCost > 0 else { return 2 }
        guard pixelCost <= budget else { return 0 }
        return max(1, budget / pixelCost - 1)
    }

    func updateNeighborhood(
        currentURL: URL,
        adjacentImages: [URL],
        mode: ImageDecodeMode,
        pixelCost: Int
    ) async {
        guard !Task.isCancelled, self.currentURL == currentURL, decodeMode == mode else {
            return
        }
        let limit = Self.neighborLimit(pixelCost: pixelCost, budget: Self.decoded.totalCostLimit)
        let neighbors = adjacentImages.prefix(limit)
        retain(currentURL, neighbors: neighbors)

        for (rank, url) in neighbors.enumerated() {
            guard !Task.isCancelled else { return }
            let priority: Operation.QueuePriority = rank < 2 ? .normal : (rank < 4 ? .low : .veryLow)
            // Reuse the overlap between successive pages. Foreground reads
            // still verify the file version before displaying cached pixels.
            if let job = loads[url]?.job {
                job.queuePriority = priority
                continue
            }
            if isCached(url, mode: mode) { continue }
            guard let version = FileVersion(url) else { continue }
            guard !Task.isCancelled, self.currentURL == currentURL, decodeMode == mode else {
                return
            }
            _ = load(url, version: version, mode: mode, priority: priority)
        }
    }

    private func setDecodeMode(_ mode: ImageDecodeMode) {
        guard decodeMode != mode else {
            return
        }

        evict(Array(loads.keys))
        decodeMode = mode
    }

    func removeAll() {
        retired = true
        evict(Array(loads.keys))
        currentURL = nil
    }

    private func load(
        _ url: URL,
        version: FileVersion,
        mode: ImageDecodeMode,
        priority: Operation.QueuePriority
    ) -> Task<ViewerImage?, Never> {
        let cacheKey = key(url, mode)
        if let existing = loads[url] {
            if existing.version == version {
                if let task = existing.task {
                    existing.job?.queuePriority = priority
                    return task
                }
                if let cached = Self.decoded.object(forKey: cacheKey) {
                    return Task { cached }
                }
            }
            evict([url])
        }

        let load = Load(version: version)
        if let entry = Self.recent.object(forKey: recentKey(url, mode)), entry.version == version {
            let pixels = entry.image.cgImage
            Self.decoded.setObject(entry.image, forKey: cacheKey, cost: pixels.bytesPerRow * pixels.height)
            loads[url] = load
            return Task { entry.image }
        }
        let job = DecodeJob(url: url, mode: mode, limit: previewLimit)
        job.queuePriority = priority
        let task = Task<ViewerImage?, Never> {
            guard !Task.isCancelled else { return nil }
            let image = await job.run()
            guard !Task.isCancelled, loads[url] === load else { return nil }
            load.task = nil
            load.job = nil
            if let image {
                let cost = image.cgImage.bytesPerRow * image.cgImage.height
                if cost <= Self.decoded.totalCostLimit {
                    Self.decoded.setObject(image, forKey: cacheKey, cost: cost)
                }
            }
            return image
        }
        load.job = job
        load.task = task
        loads[url] = load
        return task
    }

    private func retain(_ current: URL, neighbors: ArraySlice<URL>) {
        evict(loads.keys.filter { $0 != current && !neighbors.contains($0) })
    }

    private func evict(_ urls: [URL]) {
        for url in urls {
            if let entry = loads.removeValue(forKey: url) {
                entry.task?.cancel()
                entry.task = nil
                entry.job?.cancel()
            }
            if let decodeMode {
                Self.decoded.removeObject(forKey: key(url, decodeMode))
            }
        }
    }
}

private final class DecodeJob: Operation, @unchecked Sendable {
    // Full RAW development is expensive and ImageIO cannot interrupt it.
    // Limit it to one file across windows and keep preview workers available.
    private static let development: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "ImageViewer.RAW"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "ImageViewer.Decode"
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        return queue
    }()

    let url: URL
    let mode: ImageDecodeMode
    private var output: ViewerImage?

    private let limit: Int?

    init(url: URL, mode: ImageDecodeMode, limit: Int?) {
        self.limit = limit
        self.url = url
        self.mode = mode
    }

    override func main() {
        guard !isCancelled else { return }
        output = autoreleasepool { ImageDocument.decodeImage(at: url, mode: mode, limit: limit) }
    }

    func run(cameraRAW: Bool = false) async -> ViewerImage? {
        await withCheckedContinuation { continuation in
            // Operation completion runs for cancelled operations too.
            completionBlock = { [weak self] in continuation.resume(returning: self?.output) }
            (cameraRAW ? Self.development : Self.queue).addOperation(self)
        }
    }
}
