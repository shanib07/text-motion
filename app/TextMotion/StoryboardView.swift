import SwiftUI

struct StoryboardView: View {
    let project: ProjectModel
    @State private var showingNotes = false
    @State private var webFailure = false
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Revision \(project.revisionNumber)")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("Storyboard revision")
                    if let direction = project.motionDirection {
                        Text("\(direction.name)  ·  \(direction.durationSeconds) s")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if project.isSample { SampleLabel() }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            if let artifact = project.storyboard {
                ArtifactWebView(artifact: artifact) { state in
                    webFailure = state == .failed
                    project.storyboardDisplayed(state == .ready ? artifact.id : nil)
                }
                .id("\(artifact.id)/\(attempt)")
            }

            VStack(spacing: 10) {
                if webFailure {
                    Text("The storyboard could not load.").font(.subheadline)
                    Button("Reload Storyboard Page") {
                        webFailure = false
                        project.storyboardDisplayed(nil)
                        attempt += 1
                    }
                }
                ProjectStatus(project: project)
                HStack(spacing: 10) {
                    Button("Request Changes") { showingNotes = true }
                        .buttonStyle(MotionButtonStyle(primary: false))
                        .disabled(project.isBusy)
                    if project.animation != nil {
                        Button("Open Preview", action: project.showPreview)
                            .buttonStyle(MotionButtonStyle())
                            .disabled(project.isBusy)
                    } else {
                        Button("Approve & Build", action: project.approve)
                            .buttonStyle(MotionButtonStyle())
                            .disabled(!project.canApprove)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
        .background(MotionTheme.background.ignoresSafeArea())
        .navigationTitle("Storyboard")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Create", action: project.showCreate).disabled(project.isBusy)
            }
        }
        .sheet(isPresented: $showingNotes) {
            RevisionNotesView(onSubmit: project.revise)
                .presentationDetents([.medium, .large])
        }
    }
}

private struct RevisionNotesView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var notes = ""
    let onSubmit: (String) -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("What should change?").font(.headline)
                TextEditor(text: $notes)
                    .scrollContentBackground(.hidden)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(8)
                    .background(MotionTheme.panel, in: .rect(cornerRadius: 14))
                    .accessibilityLabel("Revision notes")
                    .accessibilityIdentifier("Revision notes")
                Button("Submit Changes") {
                    onSubmit(notes)
                    dismiss()
                }
                .buttonStyle(MotionButtonStyle())
                .disabled(notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(20)
            .background(MotionTheme.background.ignoresSafeArea())
            .navigationTitle("Request Changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: dismiss.callAsFunction) }
            }
        }
    }
}
