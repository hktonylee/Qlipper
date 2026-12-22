import AppKit
import ImageIO
import UniformTypeIdentifiers

struct PasteboardContent: Codable, Equatable, Sendable {
    struct Representation: Codable, Equatable, Sendable {
        let type: String
        let data: Data

        var isImage: Bool { UTType(type)?.conforms(to: .image) == true }
    }

    let items: [[Representation]]

    init(items: [[Representation]]) {
        self.items = items
    }

    init(_ text: String) {
        items = [[Representation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]]
    }

    var title: String {
        items.map { item in
            for type in [NSPasteboard.PasteboardType.fileURL, .string, .URL] {
                if let value = item.first(where: { $0.type == type.rawValue }),
                   let text = String(data: value.data, encoding: .utf8), !text.isEmpty {
                    if type == .fileURL, let url = URL(string: text) { return url.lastPathComponent }
                    return text
                }
            }
            if let image = item.first(where: \.isImage) {
                let format = UTType(image.type)?.preferredFilenameExtension?.uppercased() ?? image.type
                return "\(format) image"
            }
            guard let type = item.first?.type else { return "Clipboard item" }
            return UTType(type)?.localizedDescription ?? type
        }.joined(separator: ", ")
    }

    static let previewPixels = 56

    func thumbnail(maxPixels: Int = previewPixels) -> Data? {
        guard let image = items.first?.first(where: \.isImage),
              let source = CGImageSourceCreateWithData(image.data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxPixels]
        guard let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
            else { return nil }
        CGImageDestinationAddImage(destination, preview, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
