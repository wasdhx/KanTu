// Adapted from SimpView v2026-12-06.848bd89, ImageDocument.swift and
// AppPreferences.swift. Copyright (c) J.D. Purcell. See LICENSE.txt.
// File decoding only. Added OS availability checks and explicit SDR decoding.
import Foundation
import ImageIO

enum ImageDecodeMode: Hashable, Sendable {
    case standard
    case hdr
}

enum ImageDocument {
    nonisolated static func decodeImage(
        at url: URL,
        mode: ImageDecodeMode, limit: Int?
    ) -> ViewerImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else {
            return nil
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
            as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let maximumDimension = max(width, height)
        var commonOptions: [CFString: Any] = [
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if #available(macOS 14.0, *) {
            commonOptions[kCGImageSourceDecodeRequest] =
                mode == .hdr ? kCGImageSourceDecodeToHDR : kCGImageSourceDecodeToSDR
        }

        // Keep RAW, GIF and specialized formats on their original decoder path.
        // ImageIO uses the long edge before orientation and returns oriented pixels.
        let type = CGImageSourceGetType(source) as String? ?? ""
        let supportsPreview = ["public.jpeg", "public.png", "public.tiff", "public.heic",
                               "public.heif", "public.avif", "org.webmproject.webp",
                               "public.jpeg-xl", "public.jpeg-2000", "com.microsoft.bmp"].contains(type)
        let edge = supportsPreview && min(width, height) > 0
            ? min(limit ?? maximumDimension, maximumDimension) : maximumDimension
        // A non-rotated source needs no extra full-sized thumbnail for 1:1.
        let orientation = properties?[kCGImagePropertyOrientation] as? Int ?? 1
        if limit == nil, orientation == 1, supportsPreview,
           let image = CGImageSourceCreateImageAtIndex(source, 0, commonOptions as CFDictionary) {
            return ViewerImage(cgImage: image)
        }
        if maximumDimension > 0 {
            var thumbnailOptions = commonOptions
            thumbnailOptions[kCGImageSourceCreateThumbnailFromImageAlways] = true
            thumbnailOptions[kCGImageSourceCreateThumbnailWithTransform] = true
            thumbnailOptions[kCGImageSourceThumbnailMaxPixelSize] = edge

            if let image = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                thumbnailOptions as CFDictionary
            ) {
                if edge < maximumDimension {
                    let size = (5...8).contains(orientation)
                        ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
                    return ViewerImage(cgImage: image, originalSize: size)
                }
                return ViewerImage(cgImage: image)
            }
        }

        return CGImageSourceCreateImageAtIndex(source, 0, commonOptions as CFDictionary)
            .map { ViewerImage(cgImage: $0) }
    }
}
