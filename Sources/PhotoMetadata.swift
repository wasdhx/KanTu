import Foundation
import ImageIO
import Darwin

/// Display-only properties of the source file. Reading them never requests decoded pixels.
struct PhotoMetadata: Sendable {
    let fileBytes: Int64?
    func fileSizeText(in language: AppLanguage) -> String? {
        guard let fileBytes else { return nil }
        if fileBytes < 1000 { return language.bytes(fileBytes) }
        return ByteCountFormatter.string(fromByteCount: fileBytes, countStyle: .file)
    }

    let camera: String?
    let lens: String?
    private let focalMM: String?
    private let equivalentMM: String?

    func focalLength(in language: AppLanguage) -> String? {
        let focal = focalMM.map { $0 + " mm" }
        let equivalent = equivalentMM.map { language.equivalent($0) }
        if let focal, let equivalent { return focal + " · " + equivalent }
        return focal ?? equivalent
    }

    let aperture: String?
    let shutter: String?
    let iso: String?
    let exposureBias: String?
    let captureDate: String?

    var hasCaptureInfo: Bool {
        [camera, lens, focalMM, equivalentMM, aperture, shutter, iso, exposureBias, captureDate].contains { $0 != nil }
    }

    static func read(from url: URL) -> PhotoMetadata {
        guard url.isFileURL, !Task.isCancelled else { return PhotoMetadata(properties: [:]) }
        // Measure the file itself, even if it has no EXIF or cannot be decoded.
        // stat follows links. A broken link has no photo size of its own.
        var info = stat()
        let status = url.withUnsafeFileSystemRepresentation { path in
            path.map { stat($0, &info) } ?? -1
        }
        let bytes = status == 0 && (info.st_mode & S_IFMT) == S_IFREG ? info.st_size : nil
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithURL(url as CFURL, options),
              CGImageSourceGetCount(source) > 0, !Task.isCancelled,
              let properties = CGImageSourceCopyPropertiesAtIndex(
                  source, CGImageSourceGetPrimaryImageIndex(source), options
              ) as? [CFString: Any] else { return PhotoMetadata(properties: [:], fileBytes: bytes) }
        return PhotoMetadata(properties: properties, fileBytes: bytes)
    }

    private init(properties: [CFString: Any], fileBytes: Int64? = nil) {
        self.fileBytes = fileBytes
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let aux = properties[kCGImagePropertyExifAuxDictionary] as? [CFString: Any] ?? [:]
        let dng = properties[kCGImagePropertyDNGDictionary] as? [CFString: Any] ?? [:]

        func text(_ raw: Any?) -> String? {
            guard let string = raw as? String else { return nil }
            let cleaned = string.split { $0.isWhitespace || $0 == "\0" }.joined(separator: " ")
            return cleaned.isEmpty ? nil : cleaned
        }
        func equipment(_ make: String?, _ model: String?) -> String? {
            guard let make, let model else { return model ?? make }
            let brand = make.replacingOccurrences(of: #"(?i)\s+(corporation|inc\.?)$"#,
                                                  with: "", options: .regularExpression)
            if model.lowercased().hasPrefix(brand.lowercased()) { return model }
            return brand + " " + model
        }
        camera = equipment(text(tiff[kCGImagePropertyTIFFMake]),
                           text(tiff[kCGImagePropertyTIFFModel]) ?? text(dng[kCGImagePropertyDNGUniqueCameraModel]))
        lens = equipment(text(exif[kCGImagePropertyExifLensMake]),
                         text(exif[kCGImagePropertyExifLensModel]) ?? text(aux[kCGImagePropertyExifAuxLensModel]))

        func number(_ key: CFString) -> Double? {
            let raw = (exif[key] as? [Any])?.first ?? exif[key]
            let value = (raw as? NSNumber)?.doubleValue ?? text(raw).flatMap(Double.init)
            guard let value, value.isFinite else { return nil }
            return value
        }
        func positive(_ key: CFString) -> Double? {
            guard let value = number(key), value > 0 else { return nil }
            return value
        }
        func decimal(_ value: Double, digits: Int = 2) -> String {
            var result = String(format: "%.*f", digits, value)
            while result.last == "0" { result.removeLast() }
            if result.last == "." { result.removeLast() }
            return result
        }

        // Use the recorded 35 mm equivalent only. A crop factor cannot be inferred from pixel dimensions.
        focalMM = positive(kCGImagePropertyExifFocalLength).map { decimal($0) }
        equivalentMM = positive(kCGImagePropertyExifFocalLenIn35mmFilm).map { decimal($0) }

        // ApertureValue and ShutterSpeedValue use APEX units, unlike FNumber and ExposureTime.
        let fNumber = positive(kCGImagePropertyExifFNumber)
            ?? number(kCGImagePropertyExifApertureValue).map { exp2($0 / 2) }
        aperture = fNumber.flatMap { $0.isFinite && $0 > 0 ? "f/" + decimal($0, digits: 1) : nil }
        let seconds = positive(kCGImagePropertyExifExposureTime)
            ?? number(kCGImagePropertyExifShutterSpeedValue).map { exp2(-$0) }
        shutter = seconds.flatMap { duration in
            guard duration > 0, duration.isFinite, (1 / duration).isFinite else { return nil }
            let reciprocal = 1 / duration
            if duration <= 0.5, abs(reciprocal - reciprocal.rounded()) < 0.01 {
                return "1/" + decimal(reciprocal.rounded()) + " s"
            }
            return decimal(duration, digits: 5) + " s"
        }
        let rating = positive(kCGImagePropertyExifISOSpeedRatings)
        let speed = positive(kCGImagePropertyExifISOSpeed)
            ?? positive(kCGImagePropertyExifRecommendedExposureIndex)
            ?? positive(kCGImagePropertyExifStandardOutputSensitivity)
        iso = (rating == 65535 ? speed : rating ?? speed).map { decimal($0) }
        exposureBias = number(kCGImagePropertyExifExposureBiasValue).map {
            ($0 > 0 ? "+" : "") + decimal($0) + " EV"
        }

        // TIFF DateTime can describe the last edit. Keep the camera's original local time.
        captureDate = text(exif[kCGImagePropertyExifDateTimeOriginal]).flatMap { raw in
            guard raw.range(of: #"^[1-9]\d{3}:\d{2}:\d{2} \d{2}:\d{2}:\d{2}$"#,
                            options: .regularExpression) != nil else { return nil }
            return raw.prefix(10).replacingOccurrences(of: ":", with: "-") + raw.dropFirst(10)
        }
    }
}
