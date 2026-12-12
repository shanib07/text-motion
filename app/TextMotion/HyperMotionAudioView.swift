import SwiftUI
import UniformTypeIdentifiers

struct HyperMotionAudioView: View {
    let audio: HyperMotionAudio
    @State private var showingEditor = false
    @State private var showingVoiceoverSetup = false
    @State private var showingExportOptions = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let activity = audio.activity {
                if let progress = audio.progress {
                    ProgressView(value: progress) { Text(activity) }
                } else {
                    ProgressView(activity)
                }
                Button("Cancel", action: audio.cancel)
                    .font(.footnote)
            } else {
                HStack {
                    Button("Generate Audio", systemImage: "waveform") { audio.generate() }
                        .buttonStyle(MotionButtonStyle(primary: false))
                    Button("Generate Voiceover", systemImage: "mic", action: generateVoiceover)
                        .buttonStyle(MotionButtonStyle(primary: false))
                }
                .disabled(!audio.canEdit)

                HStack {
                    Button("Edit Audio", systemImage: "slider.horizontal.3") {
                        audio.pausePreview()
                        showingEditor = true
                    }
                    .buttonStyle(MotionButtonStyle(primary: false))
                    .disabled(!audio.canEdit)

                    Button("Export MP4", systemImage: "film") { showingExportOptions = true }
                        .buttonStyle(MotionButtonStyle(primary: audio.movie == nil))
                        .disabled(!audio.canExport)
                }
                if let movie = audio.movie {
                    if audio.movieSavedToPhotos {
                        Label("Saved to Photos", systemImage: "checkmark.circle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ShareLink(item: movie) { Label("Share MP4", systemImage: "square.and.arrow.up") }
                        .buttonStyle(MotionButtonStyle())
                }
                if audio.isMixing {
                    ProgressView("Updating mix…").font(.footnote)
                } else if audio.status != nil || audio.voiceoverStatus != nil {
                    Text([audio.status, audio.voiceoverStatus].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let error = audio.error {
                Text(error).font(.footnote).foregroundStyle(.orange).accessibilityIdentifier("HyperMotion audio error")
            }
        }
        .confirmationDialog("Export MP4", isPresented: $showingExportOptions, titleVisibility: .visible) {
            ForEach(HyperMotionMedia.ExportQuality.allCases, id: \.self) { quality in
                Button(quality.rawValue) { audio.export(quality: quality) }
            }
        }
        .sheet(isPresented: $showingEditor, onDismiss: audio.stopAudition) {
            HyperMotionAudioEditor(audio: audio)
        }
        .sheet(isPresented: $showingVoiceoverSetup, onDismiss: {
            if audio.voiceoverConnected { audio.generateVoiceover() }
        }) {
            VoiceoverSettingsView(audio: audio)
        }
    }

    private func generateVoiceover() {
        if audio.voiceoverConnected {
            audio.generateVoiceover()
        } else {
            audio.pausePreview()
            showingVoiceoverSetup = true
        }
    }
}

private struct HyperMotionAudioEditor: View {
    let audio: HyperMotionAudio
    @Environment(\.dismiss) private var dismiss
    @State private var notes = ""
    @State private var importing = false
    @State private var importTrack: HyperMotionAudio.Track = .music
    @State private var showingVoiceoverSettings = false
    @FocusState private var editingNotes: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section("Effects") {
                    ForEach(audio.effects) { effect in
                        DisclosureGroup {
                            effectControls(effect)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(effect.label)
                                Text("\(soundName(effect.sound)) · \(formattedTime(effect.start))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("HyperMotion effect \(effect.sound)")
                    }
                    Button("Add Effect", systemImage: "plus", action: audio.addEffect)
                        .disabled(audio.effects.count >= 48)
                    TextField("Change effects with AI", text: $notes, axis: .vertical)
                        .lineLimit(1...3)
                        .accessibilityIdentifier("HyperMotion audio notes")
                        .focused($editingNotes)
                    Button("Apply AI Edit", systemImage: "sparkles") {
                        editingNotes = false
                        audio.generate(notes: notes)
                    }
                        .disabled(notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .disabled(!audio.canEdit)
                Section("Music and Voiceover") {
                    recordingControls(.music)
                    recordingControls(.voiceover)
                    if audio.recordings[.music] != nil, audio.hasVoiceover {
                        Toggle("Lower music under voiceover", isOn: Binding(get: { audio.duckMusic }, set: audio.setDuckMusic))
                    }
                }
                .headerProminence(.increased)
                .disabled(!audio.canEdit)
                Section("AI Voiceover") {
                    Button("Voiceover Settings", systemImage: "gearshape") { showingVoiceoverSettings = true }
                    if audio.voiceoverConnected { narrationControls }
                }
                .disabled(!audio.canEdit)
                if let error = audio.error {
                    Text(error).font(.footnote).foregroundStyle(.orange)
                }
                if let activity = audio.activity {
                    Section {
                        ProgressView(activity)
                        Button("Cancel", action: audio.cancel)
                    }
                }
            }
            .navigationTitle("Edit Audio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showingVoiceoverSettings) { VoiceoverSettingsView(audio: audio) }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
                switch result {
                case .success(let url): audio.importAudio(url, as: importTrack)
                case .failure(let error): audio.reportImportError(error)
                }
            }
        }
    }

    @ViewBuilder private var narrationControls: some View {
        Button("Generate Voiceover", systemImage: "waveform", action: audio.generateVoiceover)
        if let draft = audio.narration {
            TextField("Language code", text: Binding(get: { draft.language }, set: { value in
                audio.editNarration { $0.language = value }
            }))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()

            Picker("Voice Actor", selection: Binding(get: { draft.voiceID }, set: { value in
                audio.editNarration { $0.voiceID = value }
            })) {
                if !audio.voiceChoices.contains(where: { $0.id == draft.voiceID }) {
                    Text(draft.voiceID.isEmpty ? "Automatic" : "Current voice").tag(draft.voiceID)
                }
                ForEach(audio.voiceChoices) { Text($0.name).tag($0.id) }
            }

            ForEach(draft.lines) { line in
                DisclosureGroup {
                    narrationLineControls(line)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(line.hasText ? line.text : "Voiceover line").lineLimit(2)
                        Text("\(formattedTime(line.start))–\(formattedTime(line.end)) · \(line.delivery.rawValue.capitalized)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        Button("Add Voiceover Line", systemImage: "plus", action: audio.addNarrationLine)
            .disabled((audio.narration?.lines.count ?? 0) >= HyperMotionNarration.maxLines)
        if let status = audio.voiceoverStatus { Text(status).font(.footnote).foregroundStyle(.secondary) }
    }

    @ViewBuilder
    private func narrationLineControls(_ line: HyperMotionNarration.Line) -> some View {
        TextField("Voiceover script", text: Binding(get: { line.text }, set: { value in
            audio.editNarrationLine(line.id) {
                $0.text = value
                $0.verbatim = true
            }
        }), axis: .vertical)
        .lineLimit(2...4)
        timingField("Start Time (s)", line.start) { value in
            audio.editNarrationLine(line.id) {
                $0.start = value
                $0.timingLocked = true
            }
        }
        timingField("End Time (s)", line.end) { value in
            audio.editNarrationLine(line.id) {
                $0.end = value
                $0.timingLocked = true
            }
        }
        Picker("Delivery", selection: Binding(get: { line.delivery }, set: { value in
            audio.editNarrationLine(line.id) { $0.delivery = value }
        })) {
            ForEach(HyperMotionNarration.Delivery.allCases) { delivery in
                Text(delivery.rawValue.capitalized).tag(delivery)
            }
        }
        Button("Remove Line", role: .destructive) { audio.removeNarrationLine(line.id) }
    }

    private func timingField(_ label: String, _ value: Double, set: @escaping @MainActor @Sendable (Double) -> Void) -> some View {
        LabeledContent(label) {
            TextField(label, value: Binding(get: { value }, set: set),
                      format: .number.precision(.fractionLength(2)))
                .labelsHidden()
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
        }
    }

    @ViewBuilder
    private func effectControls(_ effect: HyperMotionAudio.Effect) -> some View {
        Picker("Sound", selection: Binding(get: { effect.sound }, set: { choice in
            audio.edit(effect.id) { clip in
                clip.sound = choice
                clip.sourceStart = 0
                clip.duration = nil
            }
        })) {
            ForEach(HyperMotionAudio.sounds) { Text($0.name).tag($0.id) }
        }
        Button("Preview Sound", systemImage: "play.circle") { audio.listen(to: effect.sound) }
        timeSlider(effect.start) { value in audio.edit(effect.id) { $0.start = value } }
        volumeSlider(effect.volume) { value in audio.edit(effect.id) { $0.volume = value } }
        Button("Remove Effect", role: .destructive) { audio.remove(effect.id) }
    }

    @ViewBuilder
    private func recordingControls(_ track: HyperMotionAudio.Track) -> some View {
        if track == .voiceover, let take = audio.voiceTake {
            DisclosureGroup {
                volumeSlider(take.volume, set: audio.setVoiceTakeVolume)
                Button("Remove Voiceover", role: .destructive, action: audio.removeVoiceTake)
            } label: {
                VStack(alignment: .leading) {
                    Text(track.rawValue)
                    Text(take.name).font(.caption).foregroundStyle(.secondary)
                }
            }
        } else if let file = audio.recordings[track] {
            DisclosureGroup {
                timeSlider(file.start) { value in
                    audio.editRecording(track) { $0.start = value }
                }
                volumeSlider(file.volume) { value in audio.editRecording(track) { $0.volume = value } }
                Button("Remove \(track.rawValue)", role: .destructive) { audio.removeRecording(track) }
            } label: {
                VStack(alignment: .leading) {
                    Text(track.rawValue)
                    Text(file.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        let hasTrack = track == .voiceover ? audio.hasVoiceover : audio.recordings[track] != nil
        Button(hasTrack ? "Replace \(track.rawValue)" : "Add \(track.rawValue)",
               systemImage: track == .music ? "music.note" : "mic") {
            importTrack = track
            importing = true
        }
        .disabled(!audio.canEdit)
    }

    private func timeSlider(_ value: Double, set: @escaping @MainActor @Sendable (Double) -> Void) -> some View {
        slider("Start", formattedTime(value), value: value, range: 0...max(0.01, audio.duration - 0.04), set: set)
    }

    private func volumeSlider(_ value: Double, set: @escaping @MainActor @Sendable (Double) -> Void) -> some View {
        slider("Volume", "\(Int((value * 100).rounded()))%", value: value, range: 0...1, set: set)
    }

    private func slider(_ label: String, _ display: String, value: Double, range: ClosedRange<Double>,
                        set: @escaping @MainActor @Sendable (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(label, value: display)
            Slider(value: Binding(get: { min(range.upperBound, max(range.lowerBound, value)) }, set: set),
                   in: range) { Text(label) }
        }
        .disabled(!audio.canEdit)
    }

    private func formattedTime(_ time: Double) -> String { time.formatted(.number.precision(.fractionLength(2))) + "s" }

    private func soundName(_ id: String) -> String { HyperMotionAudio.sounds.first(where: { $0.id == id })?.name ?? id }
}
