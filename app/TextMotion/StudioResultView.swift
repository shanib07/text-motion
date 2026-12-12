import SwiftUI

struct StudioResultView: View {
    let project: StudioProject
    let page: HyperMotionPage
    let width: CGFloat
    let canRequestChanges: Bool
    let back: () -> Void
    let delete: () -> Void
    let revise: (String) -> Void
    let retry: () -> Void

    @State private var audio: HyperMotionAudio
    @State private var notes = ""
    @State private var previewError: String?
    @State private var playerID = UUID()
    @State private var scrubPosition: Double?
    @State private var showingVoiceoverSettings = false
    @State private var showingExport = false
    @State private var exportRequest: StudioExportView.Request?
    @FocusState private var editingNotes: Bool

    init(project: StudioProject, page: HyperMotionPage, audioFolder: URL, width: CGFloat, canRequestChanges: Bool,
         back: @escaping () -> Void, delete: @escaping () -> Void, revise: @escaping (String) -> Void,
         retry: @escaping () -> Void) {
        self.project = project
        self.page = page
        self.width = width
        self.canRequestChanges = canRequestChanges
        self.back = back
        self.delete = delete
        self.revise = revise
        self.retry = retry
        _audio = State(initialValue: HyperMotionAudio(projectDirectory: audioFolder))
    }

    var body: some View {
        resultPage
            .allowsHitTesting(exportRequest == nil)
            .accessibilityHidden(exportRequest != nil)
            .overlay {
                StudioExportView(request: exportRequest, audio: audio, close: { exportRequest = nil }, retry: startExport)
            }
    }

    private var resultPage: some View {
        VStack(spacing: 0) {
            StudioHeader(title: "Your motion", back: {
                audio.pausePreview()
                back()
            }) {
                StudioDeleteProjectButton(title: project.title) {
                    audio.pausePreview()
                    audio.cancel()
                    delete()
                }
            }
            .padding(.horizontal, 23)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    player
                    playbackSlider

                    VStack(alignment: .leading, spacing: 5) {
                        Text(project.title).font(.title2.bold()).tracking(-0.65).accessibilityAddTraits(.isHeader)
                        Text("\(duration.formatted(.number.precision(.fractionLength(0...1)))) seconds · \(project.format.aspectRatio.rawValue)")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(StudioTheme.muted)
                    }

                    audioControls
                    revisionComposer

                    if project.state == .failed || project.state == .cancelled {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(project.error ?? "The change request was cancelled.")
                                .font(.footnote)
                                .foregroundStyle(StudioTheme.muted)
                            Button("Retry changes", systemImage: "arrow.clockwise", action: retry)
                                .font(.subheadline.weight(.semibold))
                                .buttonStyle(StudioPress())
                                .disabled(!canRequestChanges)
                        }
                    }

                    Button {
                        editingNotes = false
                        showingExport = true
                    } label: {
                        StudioPrimaryLabel(title: "Export video", icon: "square.and.arrow.up")
                    }
                    .buttonStyle(StudioPress())
                    .disabled(!audio.canExport)

                    if let movie = audio.movie {
                        HStack {
                            if audio.movieSavedToPhotos {
                                Label("Saved to Photos", systemImage: "checkmark.circle")
                                    .font(.footnote).foregroundStyle(StudioTheme.muted)
                            }
                            Spacer()
                            ShareLink(item: movie) { StudioChip(title: "Share video", icon: "square.and.arrow.up") }
                                .buttonStyle(StudioPress())
                        }
                    }
                }
                .padding(.horizontal, 23)
                .padding(.top, 8)
                .padding(.bottom, 22)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onChange(of: page.id) {
            previewError = nil
            notes = ""
            scrubPosition = nil
        }
        .confirmationDialog("Export video", isPresented: $showingExport, titleVisibility: .visible) {
            ForEach(HyperMotionMedia.ExportQuality.allCases, id: \.self) { quality in
                Button(quality.rawValue) { startExport(quality) }
            }
        }
        .sheet(isPresented: $showingVoiceoverSettings, onDismiss: {
            audio.stopAudition()
            if audio.voiceoverConnected { audio.generateVoiceover() }
        }) {
            VoiceoverSettingsView(audio: audio)
        }
    }

    private func startExport(_ quality: HyperMotionMedia.ExportQuality) {
        let request = StudioExportView.Request(quality: quality, previousMovie: audio.movie)
        if audio.export(quality: quality) { exportRequest = request }
    }

    private var duration: Double { audio.timeline?.duration ?? Double(project.format.duration) }

    private var player: some View {
        let dimensions = project.format.aspectRatio.dimensions
        let ratio = if let timeline = audio.timeline {
            Double(timeline.width) / Double(timeline.height)
        } else {
            Double(dimensions.width) / Double(dimensions.height)
        }
        let playerWidth = min(max(1, width - 46), ratio * 410)
        return ZStack {
            StudioTheme.soft
            HyperMotionWebView(page: page, audio: audio, nativeControls: true) { result in
                if case .failure(let error) = result { previewError = error.localizedDescription }
            }
            .id(PlayerIdentity(page: page.id, instance: playerID))
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            if let previewError {
                VStack(spacing: 12) {
                    Text(previewError).font(.footnote).multilineTextAlignment(.center)
                    Button("Reload preview") {
                        self.previewError = nil
                        playerID = UUID()
                    }
                    .font(.subheadline.weight(.semibold))
                }
                .padding(15)
                .background(StudioTheme.paper, in: .rect(cornerRadius: 15))
                .padding(12)
            } else if audio.isReady {
                Button(action: audio.togglePlayback) {
                    ZStack {
                        Color.clear.contentShape(Rectangle())
                        if !audio.isPlaying {
                            Image(systemName: "play.fill")
                                .font(.system(size: 22, weight: .semibold))
                                .offset(x: 2)
                                .frame(width: 55, height: 55)
                                .foregroundStyle(StudioTheme.ink)
                                .background(StudioTheme.paper.opacity(0.92), in: .circle)
                        }
                    }
                }
                .buttonStyle(StudioPress())
                .accessibilityLabel(audio.isPlaying ? "Pause preview" : "Play preview")
                .disabled(audio.progress != nil)
            } else {
                ProgressView().tint(StudioTheme.ink)
            }
        }
        .frame(width: playerWidth, height: playerWidth / ratio)
        .clipShape(.rect(cornerRadius: 18))
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("Motion preview")
    }

    private struct PlayerIdentity: Hashable {
        let page: UUID
        let instance: UUID
    }

    private var playbackSlider: some View {
        VStack(spacing: 0) {
            Slider(value: Binding(
                get: { min(duration, scrubPosition ?? audio.playbackTime) },
                set: { value in
                    if scrubPosition != nil { scrubPosition = value }
                    else { audio.seekPreview(to: value) }
                }
            ), in: 0...duration, onEditingChanged: { editing in
                if editing {
                    audio.pausePreview()
                    scrubPosition = audio.playbackTime
                } else if let scrubPosition {
                    audio.seekPreview(to: scrubPosition)
                    self.scrubPosition = nil
                }
            })
            .tint(StudioTheme.ink)
            .disabled(!audio.isReady || audio.progress != nil)
            .accessibilityLabel("Preview position")
            .accessibilityValue(studioTime(scrubPosition ?? audio.playbackTime))
            HStack {
                Text(studioTime(scrubPosition ?? audio.playbackTime))
                Spacer()
                Text(studioTime(duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(StudioTheme.muted)
            .accessibilityHidden(true)
        }
    }

    private var audioControls: some View {
        let effects = !audio.effects.isEmpty && audio.effectsEnabled
        let voiceover = audio.hasVoiceover && audio.voiceoverEnabled
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    if audio.effects.isEmpty { audio.generate() }
                    else { audio.setEffectsEnabled(!effects) }
                } label: {
                    StudioChip(title: "SFX", icon: "waveform", selected: effects)
                }
                .accessibilityLabel("SFX")
                .accessibilityValue(effects ? "On" : "Off")
                .accessibilityAddTraits(effects ? .isSelected : [])
                Button {
                    if audio.hasVoiceover {
                        audio.setVoiceoverEnabled(!voiceover)
                    } else if audio.voiceoverConnected {
                        audio.generateVoiceover()
                    } else {
                        audio.pausePreview()
                        showingVoiceoverSettings = true
                    }
                } label: {
                    StudioChip(title: "Voiceover", icon: "mic", selected: voiceover)
                }
                .accessibilityLabel("Voiceover")
                .accessibilityValue(voiceover ? "On" : "Off")
                .accessibilityAddTraits(voiceover ? .isSelected : [])
            }
            .buttonStyle(StudioPress())
            .disabled(!audio.canEdit)

            if let activity = audio.activity, !audio.isExporting {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(activity)
                        Spacer()
                        Button("Cancel", action: audio.cancel).fontWeight(.semibold)
                    }
                }
                .font(.footnote)
            } else if audio.isMixing {
                ProgressView("Updating audio…").font(.footnote)
            } else if let status = audio.voiceoverStatus ?? audio.status {
                Text(status).font(.footnote).foregroundStyle(StudioTheme.muted)
            }
            if let error = audio.error {
                Text(error).font(.footnote).foregroundStyle(StudioTheme.muted)
            }
        }
    }

    private var revisionComposer: some View {
        HStack(alignment: .center, spacing: 8) {
            TextField("Describe a change…", text: $notes, axis: .vertical)
                .lineLimit(1...3)
                .focused($editingNotes)
                .accessibilityLabel("Describe a change")
            Button {
                editingNotes = false
                audio.pausePreview()
                revise(notes)
            } label: {
                Image(systemName: "arrow.up")
                    .font(.title3.weight(.semibold))
                    .frame(width: 42, height: 42)
                    .foregroundStyle(StudioTheme.paper)
                    .background(StudioTheme.ink, in: .circle)
            }
            .accessibilityLabel("Send change")
            .buttonStyle(StudioPress())
            .disabled(notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !audio.canEdit || !canRequestChanges)
        }
        .padding(.leading, 14)
        .padding(.trailing, 5)
        .padding(.vertical, 5)
        .background(.white, in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(StudioTheme.line, lineWidth: 1) }
    }
}

struct StudioDevelopmentSettings: View {
    @Environment(\.dismiss) private var dismiss
    @State var workspace: String
    let connected: Bool
    let onSave: (String) -> Void
    @State private var key = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Singapore workspace ID", text: $workspace)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("API key", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    PasteButton(payloadType: String.self) { values in
                        if let value = values.first { key = value }
                    }
                    .accessibilityLabel("Paste API key")
                } footer: {
                    Text(connected ? "Your current key is in Keychain. Enter a new key to replace it."
                         : "Use the workspace ID and API key from Alibaba Model Studio Singapore. The key is saved in Keychain.")
                }

                if let error { Text(error).foregroundStyle(.red) }
            }
            .scrollContentBackground(.hidden)
            .background(StudioTheme.paper)
            .navigationTitle("Development setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: dismiss.callAsFunction) }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).fontWeight(.semibold) }
            }
        }
        .tint(StudioTheme.ink)
    }

    private func save() {
        let workspace = workspace.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            guard SceneAPI.isWorkspace(workspace) else { throw SceneError.invalidWorkspace }
            if !key.isEmpty { try SceneCredentials.save(key) }
            else if SceneCredentials.key() == nil { throw SceneError.invalidKey }
            onSave(workspace)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
