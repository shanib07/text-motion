import Foundation
import ImageIO

enum FullScenePage {
    private static let importMapPattern = #"(?is)<script\b[^>]*\btype\s*=\s*(?:"importmap"|'importmap'|importmap)[^>]*>.*?</script\s*>"#
    private static let offlinePolicy = """
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' data:; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; connect-src 'none'; base-uri 'none'; form-action 'none'">
    """

    enum ExtractionError: LocalizedError {
        case missingDoctype, missingClosingTag, tooLarge

        var errorDescription: String? {
            switch self {
            case .missingDoctype: "The answer has no <!doctype html> declaration."
            case .missingClosingTag: "The answer ends before the closing </html> tag."
            case .tooLarge: "The HTML exceeds the app’s 1 MiB document limit."
            }
        }
    }

    private static func resource(_ name: String, _ ext: String?) throws -> Data {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext) else { throw SceneError.resources }
        return try Data(contentsOf: url)
    }

    static func instructions() throws -> String {
        let guidance = try ["full-scene", "SKILL", "style-rules", "pitfalls"]
            .map { String(decoding: try resource($0, "md"), as: UTF8.self) }
            .joined(separator: "\n\n")
        return guidance + """

        In this app the Generate Video action authorizes planning and building in one response. Return only the complete HTML. The iPhone loads and plays it. Use the browser runtime and its local assets. There is no browser network access. Three.js imports available offline are 'three', 'three/addons/geometries/RoundedBoxGeometry.js', and 'three/addons/environments/RoomEnvironment.js'. Write or inline any additional rendering code in the document. Follow the SaaS Animation skill for art direction, timing and continuity. Display all video artwork in canvas #c.
        """
    }

    static func extractHTML(_ response: String) throws -> String {
        guard let start = response.range(of: #"<!doctype\s+html\s*>"#, options: [.regularExpression, .caseInsensitive]) else {
            throw ExtractionError.missingDoctype
        }
        guard let end = response.range(of: "</html>", options: [.backwards, .caseInsensitive]),
              start.upperBound <= end.lowerBound else { throw ExtractionError.missingClosingTag }
        let raw = String(response[start.lowerBound..<end.upperBound])
        guard raw.utf8.count <= 1024 * 1024 else { throw ExtractionError.tooLarge }
        return raw
    }

    static func prepare(_ response: String, inputs: ProjectInputs) throws -> (artifact: HTMLArtifact, file: URL) {
        let artifact = try scenePreview(response, inputs: inputs)
        let folder = FileManager.default.temporaryDirectory.appending(path: artifact.path, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "Text Motion.html")
        try Data(artifact.source.utf8).write(to: file, options: [.atomic, .completeFileProtection])
        return (artifact, file)
    }

    static func scenePreview(_ response: String, inputs: ProjectInputs) throws -> HTMLArtifact {
        guard let raw = try? extractHTML(response) else { throw SceneError.response }
        var document = raw.replacingOccurrences(of: importMapPattern, with: "", options: .regularExpression)
        guard let head = document.range(of: #"<head(?:\s[^>]*)?>"#, options: [.regularExpression, .caseInsensitive]) else {
            throw SceneError.response
        }
        let assets = inputs.attachments.map { image -> [String: Any] in
            let source = CGImageSourceCreateWithData(image.data as CFData, nil)
            let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [String: Any]
            return ["name": image.name, "url": "data:image/png;base64,\(image.data.base64EncodedString())",
                    "width": properties?[kCGImagePropertyPixelWidth as String] as? Int ?? 0,
                    "height": properties?[kCGImagePropertyPixelHeight as String] as? Int ?? 0]
        }
        let parameters = try json(["exactCopy": inputs.exactCopy as Any? ?? NSNull(), "assets": assets])
        let imports = try bundledImportMap()
        let player = String(decoding: try resource("scene-player", "js"), as: UTF8.self)
        let license = String(decoding: try resource("LICENSE", nil), as: UTF8.self)
        document.insert(contentsOf: """

        <!-- \(license) -->
        \(offlinePolicy)
        <style>
        body { margin:0 !important; background:#111218 !important; visibility:hidden !important; overflow:hidden !important }
        #c { position:fixed !important; inset:0 !important; margin:auto !important; width:min(100vw,56.25vh) !important;
             height:auto !important; visibility:visible !important; z-index:2147483647 !important }
        </style>
        <script>window.TEXT_MOTION = \(parameters);</script>
        \(imports)
        <script>\(player)</script>

        """, at: head.upperBound)

        return HTMLArtifact(kind: .scene, path: UUID().uuidString, sha256: "", source: document, duration: nil)
    }

    static func pastedPreview(_ response: String) throws -> HTMLArtifact {
        var document = response.trimmingCharacters(in: .whitespacesAndNewlines)
        if document.hasPrefix("```"), document.hasSuffix("```"), let newline = document.firstIndex(of: "\n") {
            document = document[document.index(after: newline)...].dropLast(3)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard document.hasPrefix("<") else { throw SceneError.response }
        guard document.utf8.count <= 4 * 1024 * 1024 else { throw PasteError.tooLarge }

        // Apply the offline policy before processing pasted markup, including fragments with no head.
        if document.range(of: #"^<!doctype\b[^>]*>"#, options: [.regularExpression, .caseInsensitive]) == nil {
            document = "<!doctype html>\n" + document
        }
        let doctypeEnd = document.firstIndex(of: ">") ?? document.startIndex
        let imports = document.range(of: importMapPattern, options: .regularExpression) == nil
            ? try bundledImportMap() : ""
        let player = String(decoding: try resource("scene-player", "js"), as: UTF8.self)
        document.insert(contentsOf: """

        \(offlinePolicy)
        <script>window.TEXT_MOTION = {exactCopy: null, assets: []};</script>
        \(imports)
        <script>\(player)</script>

        """, at: document.index(after: doctypeEnd))
        return HTMLArtifact(kind: .document, path: UUID().uuidString, sha256: "", source: document, duration: nil)
    }

    private enum PasteError: LocalizedError {
        case tooLarge
        var errorDescription: String? { "Pasted HTML must be 4 MiB or smaller." }
    }

    private static func bundledImportMap() throws -> String {
        let modules = [
            "three": "three.module.min",
            "three/addons/geometries/RoundedBoxGeometry.js": "RoundedBoxGeometry",
            "three/addons/environments/RoomEnvironment.js": "RoomEnvironment",
        ]
        let moduleURLs = try modules.mapValues { try "data:text/javascript;base64," + resource($0, "js").base64EncodedString() }
        let imports = try json(["imports": moduleURLs])
        return "<script type=\"importmap\">\(imports)</script>"
    }

    private static func json(_ value: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value)
        return String(decoding: data, as: UTF8.self).replacingOccurrences(of: "<", with: "\\u003c")
    }
}
