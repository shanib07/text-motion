import SwiftUI

@main
struct TextMotionApp: App {
    @State private var project = ProjectModel()

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                switch project.screen {
                case .create: CreateView(project: project)
                case .storyboard: StoryboardView(project: project)
                case .preview: PreviewExportView(project: project)
                case .scene: ScenePreviewView(project: project)
                }
            }
            .tint(MotionTheme.accent)
            .preferredColorScheme(.dark)
        }
    }
}

enum MotionTheme {
    static let background = Color(red: 0.082, green: 0.086, blue: 0.114)
    static let panel = Color(red: 0.132, green: 0.139, blue: 0.182)
    static let accent = Color(red: 0.73, green: 0.67, blue: 1)
}

struct MotionButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var primary = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 48)
            .padding(.horizontal, 8)
            .foregroundStyle(primary ? Color.black : Color.primary)
            .background(primary ? MotionTheme.accent : MotionTheme.panel, in: .rect(cornerRadius: 13))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.48)
    }
}

struct ProjectStatus: View {
    let project: ProjectModel

    var body: some View {
        if let progress = project.progress {
            ProgressView(progress)
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("Project progress")
        } else if let message = project.message {
            VStack(alignment: .leading, spacing: 8) {
                Text(message).font(.subheadline).foregroundStyle(.primary)
                if project.offersNVIDIABackup {
                    Button("Generate with Step 5", action: project.generateWithNVIDIABackup)
                        .disabled(!project.canCreate)
                } else if project.canRetry {
                    Button("Retry", action: project.retry)
                } else if project.screen == .storyboard {
                    Button("Reload Storyboard", action: project.refreshStoryboard)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(MotionTheme.panel, in: .rect(cornerRadius: 12))
        }
    }
}

struct SampleLabel: View {
    var body: some View {
        Text("Sample")
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(MotionTheme.accent)
            .background(MotionTheme.accent.opacity(0.13), in: .capsule)
    }
}
