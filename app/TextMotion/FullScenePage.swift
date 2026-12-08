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

    static func instructions(for generation: SceneGeneration, hasTransparentAssets: Bool) throws -> String {
        let style = String(decoding: try resource("style-rules", "md"), as: UTF8.self)
        switch generation {
        case .storyboard, .revision:
            let puppetGuidance = hasTransparentAssets ? """
            Use a puppet rig only when a shot needs part of a supplied illustrated character or mascot to bend independently, such as a wave. Only for that shot, add puppetAsset with the zero-based index of the character cutout. The asset must have hasTransparency true and appear in that shot's stillSVG via its asset reference. Describe which parts move and which stay planted. Omit puppetAsset for rigid movement, logos, product shots, and decorative motion. Preserve the rig choice on unaffected shots in a revision.
            """ : "Omit puppetAsset. If a character is needed, plan independently moving vector parts."
            return """
            Design a numbered motion graphics storyboard for approval. Decide the ending first, then design a strong hook and connected shots. Choose 2D, 3D, or a mix according to the brief. Work from the brief and exact copy. If a previousStoryboard and revisionNotes are supplied, update the affected shots and preserve what the notes leave in place.

            Return only one JSON object with title (string), duration (seconds, from 1 to 20, default 10), and shots (in display order, normally 5–10, with fewer when the brief calls for fewer beats). Each shot has start and end (seconds), copy (string, empty if none), composition (string describing what is visible), motion (string), transition (string describing the handoff or ending hold), and stillSVG (string). Start at 0, use contiguous positive time ranges, and end exactly at duration. Honor exact on-screen wording and the requested duration. The app numbers shots in order.

            For each stillSVG return a compact self-contained 1080×1920 portrait SVG with an xmlns attribute and viewBox="0 0 1080 1920". Design a readable representative frame using actual artwork. Reference supplied images using <image href="{{asset:0}}" ...> with the correct zero-based asset index. Use only inline vector artwork, text and the provided asset references. The app displays these stills and asks the user to approve. Stop after the storyboard JSON. Animation HTML is a separate request after approval.

            Add requiresComplexMesh: true only to shots that need a custom rigid 3D mesh with complex shape features visible in motion, such as deep recesses, through-holes, hollow shells, or fitted moving parts. Omit it for flat graphics, UI panels, and objects that can be built from simple 3D shapes. Preserve the choice on unaffected shots in a revision. Keep the storyboard still in SVG.

            \(style)

            \(puppetGuidance)
            """
        case .animation(let board, let repair):
            let guideNames = ["full-scene", "pitfalls"] + (board.requiresComplexMesh ? ["forma"] : [])
            let guidance = try guideNames
                .map { String(decoding: try resource($0, "md"), as: UTF8.self) }
                .joined(separator: "\n\n")
            let modelImport = board.requiresComplexMesh ? ", and 'text-motion/forma-model'" : ""
            let formaContract = board.requiresComplexMesh ? """
            This approved storyboard requires a Forma mesh. Put exactly one <script id="text-motion-forma" type="text/plain"> block with real Forma-Pipe in the HTML head before writing the animation. Load that mesh with loadFormaModel and add it to the Three.js scene. Build the actual subject and geometry specified by the brief and approved shots. Use the guide for syntax and the runtime contract.
            """ : ""
            let repairContract = repair == nil ? "" : """
            The previous HTML reached the app but the local 3D build failed. Read previousHtml and diagnostics. Fix the reported Forma problem and return the full corrected scene. Preserve the approved storyboard, timing, text, assets, and working parts of the animation.
            """
            let puppetGuidance = board.usesPuppets ? """
            The host supplies window.Puppet for the shots with puppetAsset in the board. Use it in those shots with the approved asset index. Load the image from window.TEXT_MOTION.assets[puppetAsset].url, then create the rig once before window.ready resolves with window.Puppet.create(img, [{x, y}, ...]). Place at least two pins in source-image pixels, with pins on the parts that bend and on the parts that stay planted. Use one rig per distinct set of pins.

            In synchronous renderAt(seconds), call rig.draw(ctx, moves, x, y, scale) on the export canvas 2D context. x and y are the top-left placement in canvas pixels, and scale is canvas pixels per image pixel. moves is an array in pin order with optional {dx, dy, rot, s}. dx and dy are source-image pixels, rot is radians around the pin, and s defaults to 1. Use {} for planted pins. Derive every move from seconds, keep bends small, and preserve the approved framing and silhouette. Draw unrelated artwork with its normal layer transforms. For a Three.js shot, composite the puppet onto the 2D export canvas.
            """ : "Preserve the board's planned movement with image, vector, or 3D transforms. The puppet helper is unavailable for this board."
            return """
            The user approved the storyboard supplied in approvedStoryboard. Build that storyboard now. Preserve its approved duration, shot order, on-screen copy, compositions, assets, and transition intent. Use its stills as the visual reference and implement scene-specific movement between them. Return only one complete HTML document, from doctype to closing html tag. The iPhone runs it locally. Three.js imports available offline are 'three', 'three/addons/geometries/RoundedBoxGeometry.js', 'three/addons/environments/RoomEnvironment.js'\(modelImport). Author the CSS, JavaScript, artwork, and 3D code needed for the scene.

            \(formaContract)

            \(repairContract)

            Use width=device-width, initial-scale=1 for the page viewport. Keep the 1080×1920 canvas dimensions in its width and height attributes and size its display responsively. Base drawing coordinates on the canvas dimensions.

            Provide window.EVENTS as an array of {name, t, sound} for a separate sound pass. Use the scene's actual animation timing constants for t in seconds. Choose key motion, landings, morphs, and reveals. Use sound "whoosh" for sweeps and slides, "tick" or "pop" for transitions and UI actions, "hit" for landings, and "reveal" at the final reveal. Keep the page silent and provide cue metadata only.

            \(guidance)

            \(style)

            \(puppetGuidance)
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
    static func prepare(_ response: String, inputs: ProjectInputs, storyboard: SceneStoryboard) async throws -> PreparedScene {
        let raw = try extractHTML(response)
        let candidate = try splitForma(raw, required: storyboard.requiresComplexMesh)
        let modelGLB: String?
        if let program = candidate.program {
            modelGLB = try await FormaModeler().build(program)
        } else {
            modelGLB = nil
        }
        try Task.checkCancellation()
        let artifact = try scenePreview(candidate.html, inputs: inputs, storyboard: storyboard, modelGLB: modelGLB)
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
            throw SceneError.response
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

    private static func bundledImportMap(includeFormaModel: Bool = false) throws -> String {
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
        let moduleURLs = try modules.mapValues { file in
            var source = try resource(file, "js")
            if file == "GLTFLoader" {
                let loader = String(decoding: source, as: UTF8.self)
                    .replacingOccurrences(of: "'../utils/BufferGeometryUtils.js'", with: "'three/addons/utils/BufferGeometryUtils.js'")
                source = Data(loader.utf8)
            }
            return "data:text/javascript;base64," + source.base64EncodedString()
        }
        let imports = try json(["imports": moduleURLs])
        return "<script type=\"importmap\">\(imports)</script>"
    }

    private static func json(_ value: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value)
        return String(decoding: data, as: UTF8.self).replacingOccurrences(of: "<", with: "\\u003c")
    }
}
