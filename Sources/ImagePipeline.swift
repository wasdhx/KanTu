import Foundation
import CoreGraphics

final class ViewerImage: Sendable {
    let cgImage: CGImage
    let originalSize: CGSize
    // A camera JPEG can have the same dimensions as the RAW, but is never
    // the source for pixel-accurate viewing, editing, OCR or export.
    let isCameraPreview: Bool

    init(cgImage: CGImage, originalSize: CGSize? = nil, isCameraPreview: Bool = false) {
        self.cgImage = cgImage
        self.originalSize = originalSize ?? CGSize(width: cgImage.width, height: cgImage.height)
        self.isCameraPreview = isCameraPreview
    }

    var isPreview: Bool {
        isCameraPreview || originalSize != CGSize(width: cgImage.width, height: cgImage.height)
    }

    var isHDR: Bool {
        if #available(macOS 15.0, *), cgImage.contentHeadroom > 1 { return true }
        return cgImage.colorSpace?.isHDR() == true
    }
}

// A window owns this adapter. Only the newest foreground request may update
// the UI. The underlying cache can still reuse an outstanding neighbor decode.
@MainActor
final class ImagePipeline {
    private var cache = ImagePreloadCache()
    private var request: Task<Void, Never>?
    private var preload: Task<Void, Never>?
    private var neighbors: [URL] = []
    private var displayed: (url: URL, mode: ImageDecodeMode, cost: Int)?
    private(set) var displayedVersion: ImagePreloadCache.FileVersion?

    // Alternate sides by distance, breaking ties in the direction of travel.
    static func neighbors(in files: [URL], at index: Int, movingBackward: Bool,
                          visibleRows: Range<Int>? = nil) -> [URL] {
        var range = (index - 3)...(index + 3)
        if let rows = visibleRows, rows.contains(index) {
            range = (rows.lowerBound - 2)...(rows.upperBound - 1 + 2)
        }
        var result: [URL] = []
        for distance in 1...max(index - range.lowerBound, range.upperBound - index) {
            let offset = movingBackward ? -distance : distance
            for row in [index + offset, index - offset] where range.contains(row) && files.indices.contains(row) {
                result.append(files[row])
            }
        }
        return result
    }

    static func previewLimit(for pixels: CGSize) -> Int {
        max(1600, Int(ceil(max(pixels.width, pixels.height) / 64)) * 64)
    }

    func load(_ url: URL, neighbors: [URL], hdr: Bool, displayPixels: CGSize,
              completion: @escaping (ViewerImage?) -> Void) {
        request?.cancel()
        preload?.cancel()
        displayed = nil
        displayedVersion = nil
        // Round up to reuse the same neighborhood across small window resizes.
        let limit = Self.previewLimit(for: displayPixels)
        self.neighbors = neighbors
        let mode: ImageDecodeMode = hdr ? .hdr : .standard
        request = Task { @MainActor [weak self, cache] in
            guard !Task.isCancelled else { return }
            let decoded = await cache.image(at: url, mode: mode, limit: limit, neighbors: neighbors)
            guard !Task.isCancelled, let self else { return }
            self.displayedVersion = decoded?.version
            let result = decoded?.image
            completion(result)
            guard !Task.isCancelled else { return }
            self.displayed = (url, mode, result.map { $0.cgImage.bytesPerRow * $0.cgImage.height } ?? 0)
            self.startPreload()
        }
    }

    // Layout changes should never reload the displayed image or reset its zoom.
    func updateNeighbors(_ urls: [URL]) {
        guard urls != neighbors else { return }
        neighbors = urls
        startPreload()
    }

    private func startPreload() {
        guard let displayed else { return }
        preload?.cancel()
        preload = Task { [cache, neighbors] in
            await cache.updateNeighborhood(currentURL: displayed.url, adjacentImages: neighbors,
                                           mode: displayed.mode, pixelCost: displayed.cost)
        }
    }

    func original(at url: URL, cameraRAW: Bool = false) async -> ViewerImage? {
        await cache.original(at: url, cameraRAW: cameraRAW)
    }

    func cancel(replacingWith prepared: ImagePreloadCache? = nil) {
        request?.cancel()
        request = nil
        preload?.cancel()
        preload = nil
        displayed = nil
        displayedVersion = nil
        neighbors = []
        // A late cleanup must never evict a newer folder's in-flight images.
        let old = cache
        cache = prepared ?? ImagePreloadCache()
        Task { await old.removeAll() }
    }

    func isCached(_ url: URL, hdr: Bool) -> Bool {
        cache.isCached(url, mode: hdr ? .hdr : .standard)
    }

    deinit {
        request?.cancel()
        preload?.cancel()
        let old = cache
        Task { await old.removeAll() }
    }
}
