// Adapted from SimpView v2026-12-06.848bd89, SessionState.swift and WindowManager.swift.
// Copyright (c) J.D. Purcell. See Vendor/SimpView/LICENSE.txt.
import AppKit

enum ViewportZoomMode: String, Codable { case fit, actualSize, nativeCover, custom }
enum DisplayRange: String, Codable, CaseIterable {
    case high, constrainedHigh, standard

    func title(in language: AppLanguage) -> String {
        switch self {
        case .high: return language.hdrHigh
        case .constrainedHigh: return language.hdrMedium
        case .standard: return "SDR"
        }
    }

    static var supported: Bool {
        if #available(macOS 14, *) { return true }
        return false
    }
}

struct SessionState: Codable {
    static let currentFormatVersion = 2

    let formatVersion: Int
    let windows: [SessionWindowState]
}

struct SessionWindowState: Codable {
    let frame: SessionRect
    let imagePath: String?
    let viewport: ViewportSessionState?
    let isMiniaturized: Bool
    let favoritesMode: Bool
    let sidebarVisible: Bool
    let range: DisplayRange
}

struct ViewportSessionState: Codable {
    let zoomMode: ViewportZoomMode
    let magnification: Double
    // Image-space viewport center, normalized to the image dimensions.
    let centerX: Double
    let centerY: Double
}

struct SessionRect: Codable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double
}

// Use the viewer's own defaults domain. Never read or overwrite SimpView sessions.
struct SessionStateStore {
    let defaults: UserDefaults
    private let key = "viewerSessionV1"

    enum LoadResult {
        case none
        case loaded(SessionState)
        case unsupportedVersion
    }

    private struct Header: Decodable {
        let formatVersion: Int
    }

    func load() -> LoadResult {
        guard
            let data = defaults.data(forKey: key),
            let header = try? JSONDecoder().decode(
                Header.self,
                from: data
            )
        else {
            return .none
        }

        guard header.formatVersion == SessionState.currentFormatVersion else {
            return .unsupportedVersion
        }

        guard
            let state = try? JSONDecoder().decode(
                SessionState.self,
                from: data
            )
        else {
            return .none
        }

        return .loaded(state)
    }

    func save(_ state: SessionState) throws {
        let encoder = JSONEncoder()
        try defaults.set(encoder.encode(state), forKey: key)
    }

    @MainActor func restoredFrame(
        for savedFrame: SessionRect,
        window: NSWindow
    ) -> NSRect {
        let frame = NSRect(
            x: savedFrame.x,
            y: savedFrame.y,
            width: savedFrame.width,
            height: savedFrame.height
        )
        guard
            frame.origin.x.isFinite,
            frame.origin.y.isFinite,
            frame.size.width.isFinite,
            frame.size.height.isFinite,
            frame.size.width > 0,
            frame.size.height > 0
        else {
            return window.frame
        }

        let bestScreen = NSScreen.screens.max {
            intersectionArea(of: frame, with: $0.frame)
                < intersectionArea(of: frame, with: $1.frame)
        }
        let screen =
            bestScreen.flatMap {
                intersectionArea(of: frame, with: $0.frame) > 0
                    ? $0
                    : nil
            }
            ?? NSScreen.main
        return window.constrainFrameRect(frame, to: screen)
    }

    private func intersectionArea(
        of frame: NSRect,
        with screenFrame: NSRect
    ) -> CGFloat {
        let intersection = frame.intersection(screenFrame)
        guard !intersection.isNull else {
            return 0
        }
        return intersection.width * intersection.height
    }

}
