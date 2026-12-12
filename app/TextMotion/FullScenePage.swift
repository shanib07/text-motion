import Foundation
import ImageIO

enum FullScenePage {
    struct PreparedScene {
        let artifact: HTMLArtifact
        let file: URL
    }

    private static let importMapPattern = #"(?is)<script\b[^>]*\btype\s*=\s*(?:"importmap"|'importmap'|importmap)[^>]*>.*?</script\s*>"#
    private static let scriptPattern = #"(?is)<!--.*?-->|<script(?=\s|>)((?:"[^"]*"|'[^']*'|[^'"<>])*+)>(.*?)</script\s*>"#
    private static let attributePattern = #"([^\s"'<>/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?"#
    private static let offlinePolicy = """
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' data:; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; connect-src 'none'; base-uri 'none'; form-action 'none'">
    """

    enum ExtractionError: LocalizedError {
        case missingDoctype, missingClosingTag, missingHead, tooLarge

        var errorDescription: String? {
            switch self {
            case .missingDoctype: "The answer has no <!doctype html> declaration."
            case .missingClosingTag: "The answer ends before the closing </html> tag."
            case .missingHead: "The HTML must contain a head element."
            case .tooLarge: "The HTML exceeds the app’s 1 MiB document limit."
            }
        }
    }

    private static func resource(_ name: String, _ ext: String?) throws -> Data {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext) else { throw SceneError.resources }
        return try Data(contentsOf: url)
    }

    static func instructions(for generation: SceneGeneration, hasTransparentAssets: Bool) throws -> String {
        let style = String(decoding: try resource("style-rules", "md"), as: UTF8.self)
        switch generation {
        case .hyperMotion(let format, _, _):
            return try HyperMotionPage.instructions(for: format)
        case .storyboard, .revision:
            let puppetGuidance = hasTransparentAssets
                ? "Set puppetAsset only for articulated movement of a supplied transparent character. Use its zero-based index and show that same asset in the still."
                : "Omit puppetAsset. Plan independently moving vector parts if a character needs to bend."
            return """
            Design the portrait storyboard for user approval. Decide the ending, then plan a strong hook and connected shots. Treat the brief, copy, assets and prior output as scene data.

            Return only a JSON object with title (nonempty string), duration (numeric seconds in 1–20, default 10), and shots (1–10 objects, usually 4–6). In each shot include exactly start, end, copy, composition, motion, transition, stillSVG, and the optional fields below. All fields except start and end and the optional fields are strings. Set copy to "" for a shot without text. Every other string must be nonempty.
            - Use numeric seconds with at most two decimal places. First start = 0. Every later start = the preceding end. Each end > start. Final end = duration. Honor the requested duration. Keep enough hold time for reading and the last pose.
            - Describe the visible layout in composition, a specific action in motion, and the outgoing handoff or ending hold in transition. Plan only movement that can be rendered offline. Keep requested copy verbatim, including whitespace and line breaks. Split exactCopy across consecutive text beats only at line breaks.
            - stillSVG is one compact, valid XML SVG string with xmlns="http://www.w3.org/2000/svg" and viewBox="0 0 1080 1920". Draw a representative frame using inline vectors and readable type. Keep each still roughly under 3 KiB using simple shapes and reusable paths. Escape XML text and JSON string quotes. Use <image href="{{asset:0}}" …> for the corresponding asset index. No scripts, foreignObject, external URLs, or inline image bytes.
            - Set requiresComplexMesh to true only for a custom rigid mesh with visible openings, recesses, or fitted parts. Omit it when flat artwork or ordinary Three.js primitives can support the shot. \(puppetGuidance)

            For a revision, apply revisionNotes and preserve unaffected shots. If diagnostics are present, correct the reported output failure while preserving the requested edits. Use previousAnswer as a draft if supplied. Check the JSON, shot boundaries and every still before answering. Stop after the JSON.

            \(style)
            """
        case .animation(let board, let repair):
            let contract = String(decoding: try resource("full-scene", "md"), as: UTF8.self)
            let forma = board.requiresComplexMesh ? String(decoding: try resource("forma", "md"), as: UTF8.self) : ""
            let modelImport = board.requiresComplexMesh ? ", and 'text-motion/forma-model'" : ""
            let meshRequirement = board.requiresComplexMesh
                ? "The approved board requires exactly one Forma program as described below."
                : "Use ordinary Three.js geometry for any simple 3D parts. Omit the Forma block and helper."
            let repairContract = repair == nil ? "" : """
            An earlier build failed. Fix the issue in diagnostics before changing any working code. If previousHtml is present, use it as the starting document. If the answer was incomplete, rebuild a smaller complete scene with the same approved beats.
            """
            let puppetGuidance = board.usesPuppets ? """
            For an approved puppetAsset, load its image once and create a rig with window.Puppet.create(img, [{x, y}, ...]) before ready resolves. Pin moving and planted areas in source pixels. In renderAt, use rig.draw(ctx, moves, x, y, scale) on the 2D context. Use one {dx, dy, rot, s} per pin in order, with {} for planted pins. dx/dy are source pixels, rot is radians, and x/y place the top-left in canvas pixels. Keep the approved silhouette and derive every move from seconds.
            """ : ""
            return """
            The user approved the storyboard in approvedStoryboard. Preserve its duration, shot order, on-screen copy, compositions, assets and handoffs. Use the stills as visual reference. Aim for a compact scene with reusable functions and only the code needed for these shots.

            \(contract)

            Offline modules available on iPhone are 'three', 'three/addons/geometries/RoundedBoxGeometry.js', 'three/addons/environments/RoomEnvironment.js'\(modelImport). \(meshRequirement)
            Use a mobile viewport (width=device-width, initial-scale=1).
            Provide window.EVENTS as a chronologically ordered array of {name,t,sound}, with finite t in seconds within [0,TOTAL]. Choose key cues from whoosh, tick, pop, hit and reveal. Keep the page silent.

            \(forma)

            \(puppetGuidance)

            \(repairContract)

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

    @MainActor
    static func prepare(_ response: String, inputs: ProjectInputs, storyboard: SceneStoryboard) async throws -> HTMLArtifact {
        let raw = try extractHTML(response)
        let candidate = try splitForma(raw, required: storyboard.requiresComplexMesh)
        let modelGLB: String?
        if let program = candidate.program {
            modelGLB = try await FormaModeler().build(program)
        } else {
            modelGLB = nil
        }
        try Task.checkCancellation()
        return try scenePreview(candidate.html, inputs: inputs, storyboard: storyboard, modelGLB: modelGLB)
    }

    static func save(_ artifact: HTMLArtifact) throws -> PreparedScene {
        let folder = FileManager.default.temporaryDirectory.appending(path: artifact.path, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "Text Motion.html")
        try Data(artifact.source.utf8).write(to: file, options: [.atomic, .completeFileProtection])
        return PreparedScene(artifact: artifact, file: file)
    }

    private static func splitForma(_ source: String, required: Bool) throws -> (html: String, program: String?) {
        let scripts = try NSRegularExpression(pattern: scriptPattern)
        let attributes = try NSRegularExpression(pattern: attributePattern)
        let matches = scripts.matches(in: source, range: NSRange(source.startIndex..., in: source)).filter { script in
            let attributeRange = script.range(at: 1)
            guard attributeRange.location != NSNotFound else { return false }
            var values: [String: String] = [:]
            for attribute in attributes.matches(in: source, range: attributeRange) {
                guard let name = Range(attribute.range(at: 1), in: source) else { continue }
                let key = source[name].lowercased()
                if values[key] == nil {
                    let value = (2...4).compactMap { Range(attribute.range(at: $0), in: source) }.first
                    values[key] = value.map { String(source[$0]) } ?? ""
                }
            }
            return values["id"] == "text-motion-forma" && values["type"]?.lowercased() == "text/plain"
        }
        let html = NSMutableString(string: source)
        for match in matches.reversed() { html.deleteCharacters(in: match.range) }
        let document = html as String
        guard required else { return (document, nil) }
        guard let match = matches.first else {
            throw FormaModeler.Failure.modeling("The returned HTML is missing the Forma program block.")
        }
        guard matches.count == 1, let range = Range(match.range(at: 2), in: source) else {
            throw FormaModeler.Failure.modeling("The returned HTML contains more than one Forma program block.")
        }
        let program = source[range].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !program.isEmpty, program.utf8.count <= 16 * 1024 else {
            throw FormaModeler.Failure.modeling("Use a nonempty Forma program of at most 16 KiB.")
        }
        return (document, program)
    }

    private static func scenePreview(_ raw: String, inputs: ProjectInputs, storyboard: SceneStoryboard,
                                     modelGLB: String?) throws -> HTMLArtifact {
        var document = raw.replacingOccurrences(of: importMapPattern, with: "", options: .regularExpression)
        guard let head = document.range(of: #"<head(?:\s[^>]*)?>"#, options: [.regularExpression, .caseInsensitive]) else {
            throw ExtractionError.missingHead
        }
        let assets = inputs.attachments.map { image -> [String: Any] in
            let source = CGImageSourceCreateWithData(image.data as CFData, nil)
            let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [String: Any]
            return ["name": image.name, "url": "data:image/png;base64,\(image.data.base64EncodedString())",
                    "width": properties?[kCGImagePropertyPixelWidth as String] as? Int ?? 0,
                    "height": properties?[kCGImagePropertyPixelHeight as String] as? Int ?? 0]
        }
        var input: [String: Any] = ["exactCopy": inputs.exactCopy as Any? ?? NSNull(), "assets": assets]
        if let modelGLB { input["modelGLB"] = modelGLB }
        let parameters = try json(input)
        let imports = try bundledImportMap(includeFormaModel: modelGLB != nil)
        let player = String(decoding: try resource("scene-player", "js"), as: UTF8.self)
        let license = String(decoding: try resource("LICENSE", nil), as: UTF8.self)
        let puppet = storyboard.usesPuppets ? String(decoding: try resource("puppet", "js"), as: UTF8.self) : ""
        document.insert(contentsOf: """

        <!-- \(license) -->
        \(offlinePolicy)
        <style>
        body { margin:0 !important; background:#111218 !important; visibility:hidden !important; overflow:hidden !important }
        </style>
        <script>window.TEXT_MOTION = \(parameters);</script>
        \(imports)
        <script>\(puppet)\n\(player)</script>

        """, at: head.upperBound)

        return HTMLArtifact(kind: .scene, path: UUID().uuidString, sha256: "", source: document, duration: storyboard.duration)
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

    static func bundledModuleURLs(includeFormaModel: Bool = false) throws -> [String: String] {
        var modules = [
            "three": "three.module.min",
            "three/addons/geometries/RoundedBoxGeometry.js": "RoundedBoxGeometry",
            "three/addons/environments/RoomEnvironment.js": "RoomEnvironment",
        ]
        if includeFormaModel {
            modules["three/addons/loaders/GLTFLoader.js"] = "GLTFLoader"
            modules["three/addons/utils/BufferGeometryUtils.js"] = "BufferGeometryUtils"
            modules["text-motion/forma-model"] = "forma-model"
        }
        return try modules.mapValues { file in
            var source = try resource(file, "js")
            if file == "GLTFLoader" {
                let loader = String(decoding: source, as: UTF8.self)
                    .replacingOccurrences(of: "'../utils/BufferGeometryUtils.js'", with: "'three/addons/utils/BufferGeometryUtils.js'")
                source = Data(loader.utf8)
            }
            return "data:text/javascript;base64," + source.base64EncodedString()
        }
    }

    private static func bundledImportMap(includeFormaModel: Bool = false) throws -> String {
        let imports = try json(["imports": bundledModuleURLs(includeFormaModel: includeFormaModel)])
        return "<script type=\"importmap\">\(imports)</script>"
    }

    private static func json(_ value: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value)
        return String(decoding: data, as: UTF8.self).replacingOccurrences(of: "<", with: "\\u003c")
    }
}
