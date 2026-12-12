import ImageIO
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class ProjectImages {
    static let limit = 4
    private(set) var attachments: [ProjectAttachment]
    private(set) var isImporting = false
    private(set) var message: String?

    init(attachments: [ProjectAttachment] = []) {
        self.attachments = attachments
    }

    func restoreAttachments(_ attachments: [ProjectAttachment]) {
        self.attachments = attachments
    }

    func removeAttachment(_ id: UUID) {
        attachments.removeAll { $0.id == id }
    }

    func importAttachments(_ result: Result<[URL], any Error>) {
        guard !isImporting else { return }
        isImporting = true
        message = nil
        let remaining = Self.limit - attachments.count
        Task {
            defer { isImporting = false }
            do {
                let urls = try result.get()
                let imported = await Task.detached {
                    urls.prefix(remaining).compactMap { Self.readAttachment($0) }
                }.value
                attachments.append(contentsOf: imported)
                if urls.count > remaining { message = "You can attach up to four images." }
                else if imported.count != urls.count { message = "Some images could not be imported. Try a smaller JPG or PNG." }
            } catch {
                message = "Could not open the selected images."
            }
        }
    }

    nonisolated private static func readAttachment(_ url: URL) -> ProjectAttachment? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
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
                return ProjectAttachment(name: String(url.lastPathComponent.prefix(150)), data: data as Data,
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

struct ProjectImagesView: View {
    let images: ProjectImages
    var showsGuidance = false
    let onChoose: () -> Void
    @State private var choosingImages = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Reference images").font(.headline)
                Spacer()
                if images.isImporting {
                    ProgressView("Importing images…")
                        .font(.footnote)
                } else {
                    Button("Attach Images", systemImage: "paperclip") {
                        onChoose()
                        choosingImages = true
                    }
                    .disabled(images.attachments.count >= ProjectImages.limit)
                }
            }
            if showsGuidance {
                Text("Attach artwork to animate, or a reference for the look. Mention where a logo or screenshot should appear.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(images.attachments) { attachment in
                HStack {
                    Text(verbatim: attachment.name).lineLimit(1)
                    Spacer()
                    Button(role: .destructive) { images.removeAttachment(attachment.id) } label: {
                        Image(systemName: "xmark.circle")
                    }
                    .accessibilityLabel("Remove \(attachment.name)")
                }
                .font(.footnote)
            }
            if let message = images.message {
                Text(message).font(.footnote).foregroundStyle(.orange)
            }
        }
        .fileImporter(isPresented: $choosingImages, allowedContentTypes: [.image], allowsMultipleSelection: true,
                      onCompletion: images.importAttachments)
    }
}
