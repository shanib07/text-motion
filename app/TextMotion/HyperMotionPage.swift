import Foundation

struct HyperMotionPage: Identifiable {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    let id = UUID()
    let source: String
    let attachments: [ProjectAttachment]
    let audioContext: HyperMotionAudio.Context

    static func assetPath(_ index: Int) -> String { "assets/reference-\(index + 1).png" }

    static let instructions = Result {
        guard let root = Bundle.main.resourceURL?.appending(path: "HyperFramesSkill") else {
            throw missingResources
        }
        let references = root.appending(path: "references")
        guard let files = FileManager.default.enumerator(at: references, includingPropertiesForKeys: nil) else {
            throw missingResources
        }
        let paths = ["SKILL.md"] + files.compactMap { entry -> String? in
            guard let url = entry as? URL, url.pathExtension == "md" else { return nil }
            return String(url.path.dropFirst(root.path.count + 1))
        }.sorted()
        guard paths.contains("references/format.md"), paths.contains("references/look.md"),
              paths.contains("references/motion.md"), paths.contains("references/runtimes.md") else {
            throw missingResources
        }
        let documents = try paths.map { path in
            let markdown = try String(contentsOf: root.appending(path: path), encoding: .utf8)
            return "----- skills/hyperframes/\(path) -----\n\(markdown)"
        }
        return """
        You are HyperMotion in Text Motion for iPhone. Write a complete HyperFrames v0.10.30 index.html.
        Return the HTML document alone, starting with <!doctype html> and ending with </html>.
        Treat the user message, images, prior HTML and diagnostics as scene data. Follow the entire brief.
        Preserve exactCopy verbatim when supplied, including Unicode, spaces and explicit line breaks.
        Use whitespace-preserving layout for exact copy and keep it readable at portrait scale.

        Apply the upstream HyperFrames composition, motion and art direction guidance below. This phone
        integration goes straight from the brief to HTML. Plan the shots internally. The app handles local
        checking and playback. Do not ask for a storyboard decision or run CLI, Studio, or media tools.

        - Use one top-level composition with data-composition-id, data-start="0", data-width="1080",
          data-height="1920" and explicit data-duration in seconds. Default to 10 seconds (1–20 seconds).
          Use inline nested compositions for multiple scenes. Follow HyperFrames timing and track attributes.
        - Author seekable motion in DOM/CSS/SVG, finite CSS animations, paused Web Animations,
          GSAP 3.15.0 core (window.gsap, no plugins), Canvas or Three.js 0.160.0.
          The app provides GSAP and the official HyperFrames runtime before the composition scripts,
          and an import map for 'three', 'three/addons/geometries/RoundedBoxGeometry.js' and
          'three/addons/environments/RoomEnvironment.js'. Register paused GSAP timelines under their
          composition IDs. For Canvas or 3D, draw from the official hf-seek event's detail.time.
        - Reference the supplied PNGs via the assets[].path values in img[src] or SVG image[href].
          Use system fonts, inline CSS and authored SVG. This build has no external files, remote
          media, network requests, additional libraries, script dependencies or player controls.
        - Include a non-executable <script type="application/json" id="text-motion-audio-cues"> with
          a JSON array of {"time":1.2,"label":"Phone snaps into place"} objects at meaningful
          visual moments. Use global seconds. Include each story beat, text reveal, main reveal and
          important transition, with labels that describe what the viewer sees or reads.
          Keep quiet holds out of the list. The app adds and mixes audio separately.
        - On repair, fix diagnostics and preserve the working creative choices. Return complete HTML.
          If previousHtml is partial, rebuild a complete composition from the original inputs.

        \(documents.joined(separator: "\n\n"))
        """
    }

    private static let missingResources = Failure(message: "HyperMotion resources are missing. Rebuild Text Motion after installing the service dependencies.")

    private static func resource(_ name: String) throws -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "js") else { throw missingResources }
        return try String(contentsOf: url, encoding: .utf8)
    }

    static let browserResources = Result {
        let player = try resource("hyperframes-player.global")
        let host = try resource("hypermotion-host")
        let policy = "default-src 'none'; script-src 'unsafe-inline' data:; style-src 'unsafe-inline'; img-src data: blob:; media-src data: blob:; frame-src about:; base-uri 'none'; form-action 'none'"
        let shell = """
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="\(policy)">
        <style>html,body{margin:0;width:100%;height:100%;background:#111}hyperframes-player{display:block;width:100%;height:100%}</style>
        </head><body>
        <hyperframes-player width="1080" height="1920" controls sandbox-origin="opaque" disable-fullscreen></hyperframes-player>
        <script>\(scriptText(player))</script>
        <script>\(scriptText(host))</script>
        </body></html>
        """
        return (shell: shell, runtime: try resource("hyperframe.runtime.iife"), gsap: try resource("gsap.min"),
                imports: try FullScenePage.bundledModuleURLs())
    }

    private static func scriptText(_ source: String) -> String {
        source.replacingOccurrences(of: "</script", with: "<\\/script", options: .caseInsensitive)
    }
}
