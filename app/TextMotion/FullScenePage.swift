import Foundation
import ImageIO

enum FullScenePage {
    struct PreparedScene {
        let artifact: HTMLArtifact
        let file: URL
    }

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

    static func instructions(for generation: SceneGeneration) throws -> String {
        let style = String(decoding: try resource("style-rules", "md"), as: UTF8.self)
        switch generation {
        case .storyboard, .revision:
            return """
            Design a numbered SaaS Animation storyboard for approval. Decide the ending first, then design a strong hook and connected shots. Work from the brief and exact copy. If a previousStoryboard and revisionNotes are supplied, update the affected shots and preserve what the notes leave in place.

            Return only one JSON object with title (string), duration (seconds, from 1 to 20, default 10), and shots (in display order, normally 5–10, with fewer when the brief calls for fewer beats). Each shot has start and end (seconds), copy (string, empty if none), composition (string describing what is visible), motion (string), transition (string describing the handoff or ending hold), and stillSVG (string). Start at 0, use contiguous positive time ranges, and end exactly at duration. Honor exact on-screen wording and the requested duration. The app numbers shots in order.

            For each stillSVG return a compact self-contained 1080×1920 portrait SVG with an xmlns attribute and viewBox="0 0 1080 1920". Design a readable representative frame using actual artwork. Reference supplied images using <image href="{{asset:0}}" ...> with the correct zero-based asset index. Use only inline vector artwork, text and the provided asset references. The app displays these stills and asks the user to approve. Stop after the storyboard JSON. Animation HTML is a separate request after approval.

            \(style)
            """
        case .animation:
            let guidance = try ["full-scene", "pitfalls"]
                .map { String(decoding: try resource($0, "md"), as: UTF8.self) }
                .joined(separator: "\n\n")
            return """
            The user approved the storyboard supplied in approvedStoryboard. Build that storyboard now. Preserve its approved duration, shot order, on-screen copy, compositions, assets, and transition intent. Use its stills as the visual reference and implement scene-specific movement between them. Return only one complete HTML document, from doctype to closing html tag. The iPhone runs it locally. Three.js imports available offline are 'three', 'three/addons/geometries/RoundedBoxGeometry.js', and 'three/addons/environments/RoomEnvironment.js'. Author the CSS, JavaScript, artwork, and 3D code needed for the scene.

            Use width=device-width, initial-scale=1 for the page viewport. Keep the 1080×1920 canvas dimensions in its width and height attributes and size its display responsively. Base drawing coordinates on the canvas dimensions.

            Provide window.EVENTS as an array of {name, t, sound} for a separate sound pass. Use the scene's actual animation timing constants for t in seconds. Choose key motion, landings, morphs, and reveals. Use sound "whoosh" for sweeps and slides, "tick" or "pop" for transitions and UI actions, "hit" for landings, and "reveal" at the final reveal. Keep the page silent and provide cue metadata only.

            \(guidance)

            \(style)
            """
        }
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

    static func prepare(_ response: String, inputs: ProjectInputs, duration: Double) throws -> PreparedScene {
        let artifact = try scenePreview(response, inputs: inputs, duration: duration)
        let folder = FileManager.default.temporaryDirectory.appending(path: artifact.path, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "Text Motion.html")
        try Data(artifact.source.utf8).write(to: file, options: [.atomic, .completeFileProtection])
        return PreparedScene(artifact: artifact, file: file)
    }

    private static func scenePreview(_ response: String, inputs: ProjectInputs, duration: Double) throws -> HTMLArtifact {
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
        </style>
        <script>window.TEXT_MOTION = \(parameters);</script>
        \(imports)
        <script>\(player)</script>

        """, at: head.upperBound)

        return HTMLArtifact(kind: .scene, path: UUID().uuidString, sha256: "", source: document, duration: duration)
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
