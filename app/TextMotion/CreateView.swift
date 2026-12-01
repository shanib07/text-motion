import SwiftUI

struct CreateView: View {
    @Bindable var project: ProjectModel
    @FocusState private var focusedField: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Text Motion").font(.system(.largeTitle, design: .default).weight(.bold))
                    Text("Clean Typography  ·  10 seconds  ·  9:16")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                field("Creative brief", placeholder: "What are you announcing, and how should it feel?",
                      value: $project.brief, height: 144)
                field("Exact on-screen copy", placeholder: "Optional. Enter the words as they should appear.",
                      value: $project.exactCopy, height: 116)
                ProjectStatus(project: project)
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(MotionTheme.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            Button("Create Storyboard") {
                focusedField = nil
                project.create()
            }
            .buttonStyle(MotionButtonStyle())
            .disabled(!project.canCreate)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(MotionTheme.background)
        }
        .navigationTitle("Create")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if focusedField != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { focusedField = nil }
                }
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
