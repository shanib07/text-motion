import SwiftUI

struct PlaygroundPreview: View {
    let scene: FullScenePage.PreparedScene?
    let audio: SceneAudioExport?
    let fallbackSoundEvents: [SceneSound.Event]
    @Bindable var pasted: PastedHTMLPreview

    var body: some View {
        if let artifact = pasted.artifact, let audio {
            VStack(spacing: 12) {
                HStack {
                    Text("Pasted HTML").font(.headline)
                    Spacer()
                    Button("Change HTML", action: pasted.closePreview)
                }
                ScenePlayerView(artifact: artifact, audio: audio)
                SceneAudioControls(audio: audio, artifactID: artifact.id)
            }
            .id(artifact.id)
        } else if let scene {
            VStack(spacing: 12) {
                ScenePlayerView(artifact: scene.artifact, audio: audio)
                if let audio {
                    SceneAudioControls(audio: audio, artifactID: scene.artifact.id, fallback: fallbackSoundEvents)
                }
                ShareLink(item: scene.file) { Label("Share HTML", systemImage: "square.and.arrow.up") }
                    .buttonStyle(MotionButtonStyle())
                if audio != nil {
                    DisclosureGroup("Preview pasted HTML") { pasteInputs }
                }
            }
            .id(scene.artifact.id)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Approve the storyboard to preview the generated animation.")
                        .font(.footnote).foregroundStyle(.secondary)
                    pasteInputs
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var pasteInputs: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Pasted HTML").font(.headline)
                Spacer()
                PasteButton(payloadType: String.self) { values in
                    if let html = values.first { pasted.updateSource(html) }
                }
            }
            if pasted.source.isLarge {
                HStack {
                    Text("HTML ready · \(pasted.source.byteCount.formatted(.byteCount(style: .file)))")
                        .font(.footnote)
                        .accessibilityIdentifier("Pasted HTML size")
                    Spacer()
                    Button("Clear HTML") { pasted.updateSource("") }
                }
            } else {
                HTMLSourceEditor(text: pasted.source.text, editing: $pasted.isEditing, onChange: pasted.updateSource)
                    .padding(8)
                    .frame(height: 180)
                    .background(MotionTheme.panel, in: .rect(cornerRadius: 12))
            }
            Button("Play Pasted HTML", action: pasted.prepare)
                .buttonStyle(MotionButtonStyle())
                .disabled(pasted.source.isEmpty)
            if pasted.isPreparing { ProgressView("Preparing HTML…") }
            if let error = pasted.error { Text(error).font(.footnote).foregroundStyle(.orange) }
        }
        .disabled(pasted.isPreparing)
    }
}

@MainActor
@Observable
final class PastedHTMLPreview {
    private(set) var source = HTMLSource()
    private(set) var artifact: HTMLArtifact?
    private(set) var error: String?
    var isEditing = false
    private var preparation: Task<Void, Never>?

    var isPreparing: Bool { preparation != nil }

    func updateSource(_ html: String) {
        preparation?.cancel()
        source = HTMLSource(html)
        if source.isLarge { isEditing = false }
        error = nil
    }

    func closePreview() {
        preparation?.cancel()
        artifact = nil
    }

    func prepare() {
        guard !isPreparing, !source.isEmpty else { return }
        isEditing = false
        error = nil
        let html = source.text
        preparation = Task {
            defer { preparation = nil }
            do {
                let prepared = try await Task.detached(priority: .userInitiated) {
                    try FullScenePage.pastedPreview(html)
                }.value
                if !Task.isCancelled { artifact = prepared }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
