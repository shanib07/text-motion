import SwiftUI

struct VoiceoverSettingsView: View {
    let audio: HyperMotionAudio
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var customVoice = ""
    @State private var operation: Task<Void, Never>?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Picker("Provider", selection: Binding(get: { audio.voiceoverProvider }, set: selectProvider)) {
                    ForEach(VoiceoverProvider.allCases) { Text($0.rawValue).tag($0) }
                }
                .disabled(operation != nil)

                Section {
                    SecureField("\(audio.voiceoverProvider.rawValue) API key", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(audio.voiceoverConnected ? "Replace Key" : "Connect \(audio.voiceoverProvider.rawValue)") {
                        run {
                            try await audio.connectVoiceover(key: key)
                            key = ""
                        }
                    }
                    .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if audio.voiceoverConnected {
                        Text("Key saved in Keychain").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .disabled(operation != nil)

                if audio.voiceoverConnected {
                    Section {
                        Picker("Preferred Voice", selection: Binding(get: { audio.preferredVoice ?? "" }, set: audio.setPreferredVoice)) {
                            Text("Automatic").tag("")
                            ForEach(audio.voiceChoices) { Text($0.name).tag($0.id) }
                        }
                        TextField("Custom voice ID", text: $customVoice)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Use Voice ID") {
                            audio.setPreferredVoice(customVoice)
                            customVoice = ""
                        }
                        .disabled(!audio.voiceoverProvider.validVoiceID(customVoice.trimmingCharacters(in: .whitespacesAndNewlines)))
                        Button("Reload Voices") { run { try await audio.reloadVoiceCatalog() } }
                    } footer: {
                        if audio.voiceCatalog?.accountReadAllowed == false {
                            Text("This key can use the listed ElevenLabs presets or a voice ID. Enable Voices Read in ElevenLabs to load your account’s voices.")
                        }
                    }
                    .disabled(operation != nil)

                    Section {
                        Button("Remove Saved Key", role: .destructive) {
                            do { try audio.disconnectVoiceover() }
                            catch { self.error = error.localizedDescription }
                        }
                    }
                    .disabled(operation != nil)
                }
                if operation != nil { ProgressView("Loading voices…") }
                if let error { Text(error).foregroundStyle(.orange) }
            }
            .navigationTitle("Voiceover Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onDisappear { operation?.cancel() }
            .onAppear { loadVoices() }
        }
    }

    private func selectProvider(_ provider: VoiceoverProvider) {
        audio.selectVoiceoverProvider(provider)
        key = ""
        customVoice = ""
        error = nil
        loadVoices()
    }

    private func loadVoices() {
        if audio.voiceoverConnected, audio.voiceCatalog == nil {
            run { try await audio.reloadVoiceCatalog() }
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard operation == nil else { return }
        error = nil
        operation = Task {
            defer { operation = nil }
            do { try await work() }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}
