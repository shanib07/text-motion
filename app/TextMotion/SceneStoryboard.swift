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

    struct ValidationError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func decode(_ answer: String, inputs: ProjectInputs) throws -> Self {
        var json = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        if json.hasPrefix("```"), json.hasSuffix("```"), let newline = json.firstIndex(of: "\n") {
            json = String(json[json.index(after: newline)...].dropLast(3))
        }
        guard json.utf8.count <= 1024 * 1024, let board = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)) else {
            throw ValidationError(message: "Return one complete storyboard JSON object with the required shot fields.")
        }
        guard !board.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (1...20).contains(board.duration), (1...10).contains(board.shots.count) else {
            throw ValidationError(message: "Provide a title, a duration of 1–20 seconds, and 1–10 shots.")
        }
        var previousEnd = 0.0
        for (index, shot) in board.shots.enumerated() {
            let label = "Shot \(index + 1)"
            guard shot.start == previousEnd, shot.end > shot.start, shot.end <= board.duration else {
                throw ValidationError(message: "\(label) must start at \(previousEnd) seconds and end later within the storyboard duration.")
            }
            guard [shot.composition, shot.motion, shot.transition].allSatisfy({
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) else {
                throw ValidationError(message: "\(label) needs a composition, movement and transition note.")
            }
            let still = SVGStill(assetCount: inputs.attachments.count)
            guard still.check(shot.stillSVG) else {
                throw ValidationError(message: "\(label) needs valid 1080×1920 SVG artwork using only inline elements and supplied asset references.")
            }
            if let asset = shot.puppetAsset {
                guard inputs.attachments.indices.contains(asset), inputs.attachments[asset].hasTransparency,
                      still.assetIndices.contains(asset) else {
                    throw ValidationError(message: "\(label) must show its referenced transparent puppet asset in the SVG.")
                }
            }
            previousEnd = shot.end
        }
        guard previousEnd == board.duration else {
            throw ValidationError(message: "The last shot must end at the storyboard duration (\(board.duration) seconds).")
        }
        if let exactCopy = inputs.exactCopy {
            let combined = board.shots.map(\.copy).filter { !$0.isEmpty }.joined(separator: "\n")
            guard combined.utf8.elementsEqual(exactCopy.utf8) else {
                throw ValidationError(message: "The shot copy must preserve the supplied exact copy, including spaces and line breaks.")
            }
        }
        return board
    }

    private final class SVGStill: NSObject, XMLParserDelegate {
        let assetCount: Int
        private(set) var assetIndices: Set<Int> = []
        private var foundRoot = false
        private var valid = true

        init(assetCount: Int) { self.assetCount = assetCount }

        func check(_ svg: String) -> Bool {
            guard !svg.isEmpty, svg.utf8.count <= 16 * 1024, !svg.contains("<!DOCTYPE") else { return false }
            let parser = XMLParser(data: Data(svg.utf8))
            parser.delegate = self
            return parser.parse() && valid && foundRoot
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String]) {
            if !foundRoot {
                let box = attributes["viewBox"]?.split { $0.isWhitespace || $0 == "," }.map { Double($0) }
                valid = name == "svg" && attributes["xmlns"] == "http://www.w3.org/2000/svg" && box == [0, 0, 1080, 1920]
                foundRoot = true
            }
            if ["script", "foreignObject"].contains(name.split(separator: ":").last ?? "") { valid = false }
            for key in ["href", "xlink:href"] {
                guard let reference = attributes[key], !reference.hasPrefix("#") else { continue }
                if name == "image", reference.hasPrefix("{{asset:"), reference.hasSuffix("}}"),
                   let index = Int(reference.dropFirst(8).dropLast(2)), (0..<assetCount).contains(index),
                   reference == "{{asset:\(index)}}" {
                    assetIndices.insert(index)
                } else {
                    valid = false
                }
            }
            if !valid { parser.abortParsing() }
        }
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
