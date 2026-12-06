import SwiftUI
import WebKit

@MainActor
@Observable
final class SceneAudioExport {
    private(set) var file: URL?
    private(set) var error: String?
    private(set) var isReady = false
    private(set) var artifactID: String?
    private var generation: UUID?
    @ObservationIgnored private weak var webView: WKWebView?
    @ObservationIgnored private weak var playback: PreviewPlayback?

    var isGenerating: Bool { generation != nil }

    func attach(_ view: WKWebView, artifactID: String, playback: PreviewPlayback? = nil) {
        if self.artifactID != artifactID {
            self.artifactID = artifactID
            file = nil
            error = nil
            generation = nil
        }
        webView = view
        self.playback = playback
        playback?.useSoundtrack(file)
        isReady = true
    }

    func detach(_ view: WKWebView) {
        guard webView === view else { return }
        webView = nil
        playback = nil
        isReady = false
    }

    func generate(fallback: [SceneSound.Event]) async {
        guard let webView, !isGenerating, file == nil else { return }
        let generation = UUID()
        self.generation = generation
        error = nil
        defer { if self.generation == generation { self.generation = nil } }
        do {
            let source = try await webView.callAsyncJavaScript("""
                const events = Array.isArray(window.EVENTS) ? window.EVENTS.slice(0, 128) : [];
                const cues = events.filter(event => Number.isFinite(event?.t)).map(event => ({
                  t: event.t,
                  name: typeof event.name === 'string' ? event.name.slice(0, 80) :
                    typeof event.id === 'string' ? event.id.slice(0, 80) : '',
                  sound: typeof event.sound === 'string' ? event.sound.slice(0, 20) : null
                }));
                return JSON.stringify({ duration: Number.isFinite(window.TOTAL) ? window.TOTAL : null, events: cues });
                """, contentWorld: .page)
            guard self.generation == generation else { return }
            guard let json = source as? String else { throw SceneSound.GenerationError.missingEvents }
            let timeline = try JSONDecoder().decode(SceneSound.Timeline.self, from: Data(json.utf8))
            let output = try await Task.detached(priority: .userInitiated) {
                try SceneSound.write(timeline: timeline, fallback: fallback)
            }.value
            guard self.generation == generation else { return }
            file = output
            playback?.useSoundtrack(output)
        } catch {
            guard self.generation == generation else { return }
            self.error = (error as? SceneSound.GenerationError)?.localizedDescription ?? "Audio generation failed. Try again."
        }
    }
}

struct SceneAudioControls: View {
    let audio: SceneAudioExport
    let artifactID: String
    var fallback: [SceneSound.Event] = []

    var body: some View {
        if audio.isReady && audio.artifactID == artifactID {
            if let file = audio.file {
                ShareLink(item: file) { Label("Share WAV", systemImage: "square.and.arrow.up") }
                    .buttonStyle(MotionButtonStyle(primary: false))
            } else {
                Button("Generate Audio", systemImage: "waveform") {
                    Task { await audio.generate(fallback: fallback) }
                }
                .buttonStyle(MotionButtonStyle(primary: false))
                .disabled(audio.isGenerating)
                if audio.isGenerating { ProgressView("Generating audio…") }
                if let error = audio.error {
                    Text(error).font(.footnote).foregroundStyle(.orange)
                }
            }
        }
    }
}
