import SwiftUI

struct ScenePlayerView: View {
    let artifact: HTMLArtifact
    var audio: SceneAudioExport? = nil
    @State private var playback = PreviewPlayback()
    @State private var state: ArtifactWebView.State?
    @State private var reload = 0

    private var isPasted: Bool { artifact.kind == .document }

    var body: some View {
        if isPasted {
            surface
                .frame(maxHeight: .infinity)
                .background(MotionTheme.panel)
                .clipShape(.rect(cornerRadius: 14))
            if playback.isReady {
                SceneTransport(playback: playback)
            } else {
                if let error = playback.error { Text(error).font(.subheadline) }
                Button("Replay Preview", systemImage: "arrow.counterclockwise", action: reloadPreview)
                    .buttonStyle(MotionButtonStyle(primary: false))
            }
        } else {
            VStack(spacing: 12) {
                surface
                    .aspectRatio(9.0 / 16, contentMode: .fit)
                    .frame(maxHeight: .infinity)
                    .clipShape(.rect(cornerRadius: 14))
                    .layoutPriority(1)
                if state == .failed || playback.error != nil {
                    Text(playback.error ?? "The HTML scene could not start.")
                        .font(.subheadline)
                    Button("Reload Preview", action: reloadPreview)
                }
                SceneTransport(playback: playback)
            }
        }
    }

    private var surface: some View {
        ZStack {
            ArtifactWebView(artifact: artifact, playback: playback, audio: audio) { state = $0 }
                .id("\(artifact.id)/\(reload)")
            if state == nil {
                ProgressView(isPasted ? "Loading HTML…" : "Loading HTML scene…")
            }
            if isPasted && state == .failed { Text("The HTML preview could not load.") }
        }
    }

    private func reloadPreview() {
        state = nil
        reload += 1
    }
}

private struct SceneTransport: View {
    let playback: PreviewPlayback

    var body: some View {
        HStack(spacing: 12) {
            Button(action: playback.toggle) {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(playback.isPlaying ? "Pause Animation" : "Play Animation")
            .accessibilityValue(playback.isSoundPlaying ? "Playing with sound" : "")
            .accessibilityIdentifier("Scene playback")
            .disabled(!playback.canToggle)
            Slider(value: Binding(get: { playback.position }, set: playback.seek), in: 0...playback.duration) {
                Text("Animation position")
            }
            .disabled(!playback.isReady)
            Text(String(format: "%.1f / %.1f s", playback.position, playback.duration))
                .font(.caption.monospacedDigit())
                .accessibilityIdentifier("Scene time")
        }
        if let error = playback.soundError {
            Text(error).font(.footnote).foregroundStyle(.orange)
        }
    }
}
