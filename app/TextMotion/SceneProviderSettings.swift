import SwiftUI

struct SceneProviderSettings: View {
    @Environment(\.dismiss) private var dismiss
    let project: ProjectModel
    @State private var provider: SceneProvider
    @State private var workspace: String
    @State private var key = ""
    @State private var message: String?
    @FocusState private var editingWorkspace: Bool

    init(project: ProjectModel) {
        self.project = project
        _provider = State(initialValue: project.sceneProvider)
        _workspace = State(initialValue: project.sceneWorkspace)
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Model", selection: $provider) {
                    ForEach(SceneProvider.allCases) { model in
                        Text(model.name).tag(model)
                    }
                }
                .pickerStyle(.inline)
                .onChange(of: provider) {
                    key = ""
                    message = nil
                }
                if provider != .pairedMac {
                    Section {
                        if provider == .qwen {
                            TextField("Singapore workspace ID", text: $workspace)
                                .focused($editingWorkspace)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        SecureField(provider.usesNVIDIA ? "NVIDIA API key" : "API key", text: $key)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if provider == .qwen {
                            PasteButton(payloadType: String.self) { values in
                                if let pastedKey = values.first {
                                    key = pastedKey
                                    message = nil
                                    editingWorkspace = false
                                }
                            }
                            .accessibilityIdentifier("Paste API key")
                        }
                    } footer: {
                        if provider == .qwen {
                            Text("Copy the Workspace ID from Workspaces in the Model Studio Singapore console.")
                        }
                        if SceneCredentials.key(for: provider) != nil {
                            Text("Leave the key field empty to keep the key saved in Keychain.")
                        } else {
                            Text("The API key is stored in this device’s Keychain.")
                        }
                    }
                }
                if let message { Text(message).foregroundStyle(.red) }
            }
            .navigationTitle("AI Provider")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: dismiss.callAsFunction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                }
            }
        }
    }

    private func save() {
        do {
            try project.saveSceneProvider(provider, workspace: workspace, key: key)
            dismiss()
        } catch {
            message = error.localizedDescription
        }
    }
}
