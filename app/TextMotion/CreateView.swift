import SwiftUI

struct CreateView: View {
    @Bindable var project: ProjectModel
    @State private var showingProvider = false
    @State private var showingStoryboard = false
    @FocusState private var focusedField: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Text Motion").font(.system(.largeTitle, design: .default).weight(.bold))
                    Text(project.usesSceneAPI ? "\(project.sceneProvider.name)  ·  9:16" : "Paired Mac  ·  9:16")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                field("Creative brief", placeholder: "What are you announcing, and how should it feel?",
                      value: $project.brief, height: 144)
                field("Exact on-screen copy", placeholder: "Optional. Enter the words as they should appear.",
                      value: $project.exactCopy, height: 116)
                ProjectImagesView(images: project.images, showsGuidance: true) { focusedField = nil }
                    .disabled(project.isBusy)
                ProjectStatus(project: project)
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(MotionTheme.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            Button(!project.usesSceneAPI && project.generatesVideoDirectly ? "Generate Video" : "Create Storyboard") {
                focusedField = nil
                if project.usesSceneAPI {
                    if SceneCredentials.key(for: project.sceneProvider) == nil {
                        showingProvider = true
                    } else {
                        showingStoryboard = true
                    }
                } else {
                    project.create()
                }
            }
            .buttonStyle(MotionButtonStyle())
            .disabled(!project.canCreate)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(MotionTheme.background)
        }
        .task(id: project.sceneProvider) { await project.loadServiceMode() }
        .sheet(isPresented: $showingProvider) { SceneProviderSettings(project: project) }
        .navigationDestination(isPresented: $showingStoryboard) {
            PlaygroundView(project: project, mode: .create)
        }
        .navigationTitle("Create")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if focusedField != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { focusedField = nil }
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink("Playground") { PlaygroundView(project: project) }
                        .disabled(project.isBusy || project.images.isImporting)
                }
            }
            ToolbarItem(placement: .topBarLeading) {
                Button("AI Provider", systemImage: "gearshape") { showingProvider = true }
                    .disabled(project.isBusy)
            }
        }
    }

    private func field(_ label: String, placeholder: String, value: Binding<String>, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.headline)
            ZStack(alignment: .topLeading) {
                if value.wrappedValue.isEmpty {
                    Text(placeholder)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 15)
                        .padding(.top, 14)
                        .accessibilityHidden(true)
                }
                TextEditor(text: value)
                    .focused($focusedField, equals: label)
                    .scrollContentBackground(.hidden)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(8)
                    .accessibilityLabel(label)
                    .accessibilityIdentifier(label)
            }
            .frame(height: height)
            .background(MotionTheme.panel, in: .rect(cornerRadius: 14))
        }
    }
}
