import Foundation
import ImageIO
import UniformTypeIdentifiers

struct SceneStoryboard: Codable, Sendable {
    struct Shot: Codable, Sendable {
        let start: Double
        let end: Double
        let copy: String
        let composition: String
        let motion: String
        let transition: String
        let stillSVG: String
        let puppetAsset: Int?
        let requiresComplexMesh: Bool?
    }

    let title: String
    let duration: Double
    let shots: [Shot]
    var usesPuppets: Bool { shots.contains { $0.puppetAsset != nil } }
    var requiresComplexMesh: Bool { shots.contains { $0.requiresComplexMesh == true } }

    static func decode(_ answer: String, attachments: [ProjectAttachment]) throws -> Self {
        var json = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        if json.hasPrefix("```"), json.hasSuffix("```"), let newline = json.firstIndex(of: "\n") {
            json = String(json[json.index(after: newline)...].dropLast(3))
        }
        guard let board = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)),
              !board.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (1...20).contains(board.duration), (1...10).contains(board.shots.count) else {
            throw SceneError.storyboardResponse
        }
        var previousEnd = 0.0
        for shot in board.shots {
            let svg = shot.stillSVG.trimmingCharacters(in: .whitespacesAndNewlines)
            guard abs(shot.start - previousEnd) < 0.02, shot.start >= 0, shot.end > shot.start,
                  !shot.composition.isEmpty, !shot.motion.isEmpty, !shot.transition.isEmpty,
                  svg.hasPrefix("<svg "), svg.hasSuffix("</svg>") else { throw SceneError.storyboardResponse }
            if let index = shot.puppetAsset {
                guard attachments.indices.contains(index), attachments[index].hasTransparency,
                      svg.contains("{{asset:\(index)}}") else { throw SceneError.storyboardResponse }
            }
            previousEnd = shot.end
        }
        guard abs(previousEnd - board.duration) < 0.02 else { throw SceneError.storyboardResponse }
        return board
    }

    func preview(attachments: [ProjectAttachment]) -> HTMLArtifact {
        let assets = attachments.map { "data:image/png;base64," + Self.thumbnail($0.data).base64EncodedString() }
        let panels = shots.enumerated().map { index, shot in
            var svg = shot.stillSVG
            for (index, url) in assets.enumerated() {
                svg = svg.replacingOccurrences(of: "{{asset:\(index)}}", with: url)
            }
            let image = Data(svg.utf8).base64EncodedString()
            let time = "\(shot.start.formatted(.number.precision(.fractionLength(0...2))))–\(shot.end.formatted(.number.precision(.fractionLength(0...2)))) s"
            return """
            <article>
              <h2>Shot \(index + 1) <span>\(time)</span></h2>
              <img src="data:image/svg+xml;base64,\(image)" alt="Storyboard still for shot \(index + 1)">
              <p>\(Self.escape(shot.composition))</p>
              \(shot.copy.isEmpty ? "" : "<blockquote>\(Self.escape(shot.copy))</blockquote>")
              <dl><dt>Movement</dt><dd>\(Self.escape(shot.motion))</dd>
              <dt>Transition</dt><dd>\(Self.escape(shot.transition))</dd></dl>
            </article>
            """
        }.joined(separator: "\n")
        let document = """
        <!doctype html><html lang="en"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:">
        <style>
        body { margin: 0; color: #f5f4fb; background: #15161d; font: 16px -apple-system,sans-serif; }
        h1 { font-size: 22px; margin: 0 0 12px; }
        h2 { font-size: 16px; margin: 0 0 12px; }
        h2 span { color: #bbb7cc; float: right; font-weight: normal; font-variant-numeric: tabular-nums; }
        article { background: #22242e; padding: 14px; border-radius: 14px; margin-bottom: 14px; }
        img { display: block; width: 100%; height: 240px; object-fit: contain; }
        dt { font-weight: 600; margin: 8px 0 2px; }
        dd { margin: 0; color: #d3d0e0; }
        blockquote { margin: 12px 0; color: #bcabff; white-space: pre-wrap; }
        </style></head><body><h1>\(Self.escape(title))</h1>\(panels)</body></html>
        """
        return HTMLArtifact(kind: .storyboard, path: UUID().uuidString, sha256: "", source: document, duration: nil)
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func thumbnail(_ data: Data) -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 400,
        ]
        let result = NSMutableData()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(result, UTType.png.identifier as CFString, 1, nil)
        else { return data }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? result as Data : data
    }
}
