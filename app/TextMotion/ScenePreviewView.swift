import SwiftUI

struct ScenePreviewView: View {
    let project: ProjectModel

    var body: some View {
        VStack(spacing: 12) {
            if let artifact = project.sceneArtifact {
                ScenePlayerView(artifact: artifact)
            }
            if let file = project.sceneFile {
                ShareLink(item: file) { Label("Share HTML", systemImage: "square.and.arrow.up") }
                    .buttonStyle(MotionButtonStyle())
            }
        }
        .padding(20)
        .background(MotionTheme.background.ignoresSafeArea())
        .navigationTitle("HTML Preview")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("New Video", action: project.showCreate)
            }
        }
    }
}

struct ScenePlayerView: View {
    let artifact: HTMLArtifact
    @State private var playback = PreviewPlayback()
    @State private var failed = false
    @State private var reload = 0

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                ArtifactWebView(artifact: artifact, playback: playback) { state in failed = state == .failed }
                    .id("\(artifact.id)/\(reload)")
                if !playback.isReady && !failed && playback.error == nil {
                    ProgressView("Loading HTML scene…")
                }
            }
            .aspectRatio(9.0 / 16, contentMode: .fit)
            .frame(maxHeight: .infinity)
            .clipShape(.rect(cornerRadius: 14))
            .layoutPriority(1)
            if failed || playback.error != nil {
                Text(playback.error ?? "The HTML scene could not start.")
                    .font(.subheadline)
                Button("Reload Preview") {
                    failed = false
                    reload += 1
                }
            }
            HStack(spacing: 12) {
                Button(action: playback.toggle) {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(playback.isPlaying ? "Pause Animation" : "Play Animation")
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
        }
    }
}
