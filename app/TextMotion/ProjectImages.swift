import CoreTransferable
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class ProjectImages {
    static let limit = 4
    private(set) var attachments: [ProjectAttachment]
    private(set) var isImporting = false
    private(set) var message: String?

    var remainingSlots: Int { max(0, Self.limit - attachments.count) }

    init(attachments: [ProjectAttachment] = []) {
        self.attachments = attachments
    }

    func restoreAttachments(_ attachments: [ProjectAttachment]) {
        self.attachments = attachments
    }

    func removeAttachment(_ id: UUID) {
        attachments.removeAll { $0.id == id }
    }

    func importFiles(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls):
            importAttachments(count: urls.count) { remaining in
                await Task.detached {
                    urls.prefix(remaining).compactMap(Self.readAttachment)
                }.value
            }
        case .failure:
            message = "Could not open the selected images."
        }
    }

    func importPhotos(_ items: [PhotosPickerItem]) {
        let names = (1...Self.limit).map { "Photo \($0)" }.filter { name in
            !attachments.contains { $0.name == name }
        }
        importAttachments(count: items.count) { remaining in
            var imported: [ProjectAttachment] = []
            for (item, name) in zip(items.prefix(remaining), names) {
                guard let photo = try? await item.loadTransferable(type: PickedPhoto.self) else { continue }
                let attachment = await Task.detached { () -> ProjectAttachment? in
                    guard let source = CGImageSourceCreateWithData(photo.data as CFData, nil) else { return nil }
                    return Self.makeAttachment(from: source, name: name)
                }.value
                if let attachment {
                    imported.append(attachment)
                }
            }
            return imported
        }
    }

    private func importAttachments(count: Int, load: @escaping (Int) async -> [ProjectAttachment]) {
        guard !isImporting, count > 0 else { return }
        isImporting = true
        message = nil
        let remaining = remainingSlots
        Task {
            defer { isImporting = false }
            let imported = await load(remaining)
            attachments.append(contentsOf: imported)
            if imported.count < min(count, remaining) {
                message = "Some images could not be imported. Try a smaller JPG or PNG."
            } else if count > remaining {
                message = "You can attach up to four images."
            }
        }
    }

    private struct PickedPhoto: Transferable {
        let data: Data

        static var transferRepresentation: some TransferRepresentation {
            DataRepresentation(importedContentType: .image) { data in
                Self(data: data)
            }
        }
    }

    nonisolated private static func readAttachment(_ url: URL) -> ProjectAttachment? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return makeAttachment(from: source, name: url.lastPathComponent)
    }

    nonisolated private static func makeAttachment(from source: CGImageSource, name: String) -> ProjectAttachment? {
        for size in [1536, 1024, 768] {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: size
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(destination, image, nil)
            if CGImageDestinationFinalize(destination), data.length <= 2 * 1024 * 1024 {
                return ProjectAttachment(name: String(name.prefix(150)), data: data as Data,
                                         hasTransparency: Self.hasTransparency(image))
            }
        }
        return nil
    }

    nonisolated private static func hasTransparency(_ image: CGImage) -> Bool {
        let rgba = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard [.premultipliedFirst, .premultipliedLast, .first, .last, .alphaOnly].contains(image.alphaInfo),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: rgba),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        var hasClearPixel = false
        var hasVisiblePixel = false
        for y in 0..<image.height {
            let row = pixels + y * context.bytesPerRow
            for x in 0..<image.width {
                let alpha = row[x * 4 + 3]
                hasClearPixel = hasClearPixel || alpha < 16
                hasVisiblePixel = hasVisiblePixel || alpha >= 128
                if hasClearPixel && hasVisiblePixel { return true }
            }
        }
        return false
    }
}
