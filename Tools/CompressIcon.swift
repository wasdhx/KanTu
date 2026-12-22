// Repack iconutil's large PNG entries as JPEG 2000, keeping transparency,
// point-size/scale identifiers and the original small icons.
import Foundation
import ImageIO

enum IconError: Error { case invalidContainer, invalidImage, badEncoding, invalidOutput }

func chunk(_ type: String, _ payload: Data) -> Data {
    var size = UInt32(payload.count + 8).bigEndian
    return Data(type.utf8) + Data(bytes: &size, count: 4) + payload
}

func encode(_ source: Data, quality: Double) throws -> Data {
    guard let input = CGImageSourceCreateWithData(source as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(input, 0, nil) else { throw IconError.invalidImage }
    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(output, "public.jpeg-2000" as CFString, 1, nil)
    else { return source }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    guard CGImageDestinationFinalize(destination), output.length > 0 else { throw IconError.badEncoding }
    return output.length < source.count ? output as Data : source
}

func compress(_ original: Data) throws -> Data {
    guard original.count >= 8, original.prefix(4) == Data("icns".utf8) else { throw IconError.invalidContainer }
    let quality = ["ic08": 0.95, "ic13": 0.95, "ic09": 0.85, "ic14": 0.85, "ic10": 0.70]
    var entries = Data()
    var offset = 8
    while offset < original.count {
        guard offset + 8 <= original.count else { throw IconError.invalidContainer }
        let type = String(decoding: original[offset..<(offset + 4)], as: UTF8.self)
        let size = original[(offset + 4)..<(offset + 8)].reduce(0) { $0 * 256 + Int($1) }
        guard size >= 8, offset + size <= original.count else { throw IconError.invalidContainer }
        // Keep the original file if a future iconutil supplies an offset table.
        if type == "TOC " { return original }
        let payload = Data(original[(offset + 8)..<(offset + size)])
        if let q = quality[type], payload.starts(with: [137, 80, 78, 71]) {
            entries.append(chunk(type, try encode(payload, quality: q)))
        } else {
            entries.append(original[offset..<(offset + size)])
        }
        offset += size
    }
    return chunk("icns", entries)
}

let input = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
let result = try compress(input)
guard let src = CGImageSourceCreateWithData(result as CFData, nil) else { throw IconError.invalidOutput }
let sizes = (0..<CGImageSourceGetCount(src)).compactMap { i -> Int? in
    guard let image = CGImageSourceCreateImageAtIndex(src, i, nil), image.width == image.height,
          image.alphaInfo != .none else { return nil }
    return image.width
}
guard sizes.sorted() == [16, 32, 32, 64, 128, 256, 256, 512, 512, 1024] else { throw IconError.invalidOutput }
try result.write(to: URL(fileURLWithPath: CommandLine.arguments[2]), options: .atomic)
print("ICNS: \(input.count) -> \(result.count) bytes")
