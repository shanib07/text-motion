import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

enum StudioTheme {
    static let paper = Color(red: 247/255, green: 248/255, blue: 243/255)
    static let ink = Color(red: 23/255, green: 23/255, blue: 21/255)
    static let muted = Color(red: 102/255, green: 104/255, blue: 96/255)
    static let soft = Color(red: 235/255, green: 237/255, blue: 230/255)
    static let line = Color(red: 221/255, green: 223/255, blue: 216/255)
    static let lime = Color(red: 220/255, green: 250/255, blue: 135/255)
    static let accent = Color(red: 168/255, green: 211/255, blue: 73/255)
    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.86)
}

struct StudioPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.48)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : StudioTheme.spring, value: configuration.isPressed)
    }
}

struct StudioPrimaryLabel: View {
    let title: String
    let icon: String

    var body: some View {
        Label(title, systemImage: icon)
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 51)
            .foregroundStyle(StudioTheme.paper)
            .background(StudioTheme.ink, in: .capsule)
    }
}

struct StudioChip: View {
    let title: String
    var icon: String? = nil
    var selected = false

    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.subheadline.weight(.semibold)) }
            if !title.isEmpty { Text(title).font(.subheadline.weight(.medium)) }
        }
        .padding(.horizontal, 13)
        .frame(minWidth: 40, minHeight: 42)
        .foregroundStyle(StudioTheme.ink)
        .background(selected ? StudioTheme.lime : StudioTheme.soft, in: .capsule)
    }
}

struct StudioHeader<Trailing: View>: View {
    let title: String
    let back: () -> Void
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        Text(title)
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .leading) {
                Button(action: back) {
                    Image(systemName: "arrow.left")
                        .font(.title3.weight(.semibold))
                        .frame(width: 44, height: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(StudioPress())
                .accessibilityLabel("Back")
            }
            .overlay(alignment: .trailing, content: trailing)
            .frame(minHeight: 52)
    }
}

struct StudioDeleteProjectButton: View {
    let title: String
    let delete: () -> Void

    @State private var confirming = false

    var body: some View {
        Button(role: .destructive) { confirming = true } label: {
            Image(systemName: "trash")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.red)
                .frame(width: 44, height: 44, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(StudioPress())
        .accessibilityLabel("Delete project")
        .alert("Delete project?", isPresented: $confirming) {
            Button("Delete", role: .destructive, action: delete)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("“\(title)” and its saved audio will be removed from Flow Motion.")
        }
    }
}

struct MotionStudioView: View {
    private enum Tab: String, CaseIterable {
        case create = "Create", projects = "Projects", profile = "Profile"

        var icon: String {
            switch self {
            case .create: "house"
            case .projects: "square.stack"
            case .profile: "person.crop.circle"
            }
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("TextMotionSceneWorkspace") private var workspace = ""
    @State private var studio = MotionStudio()
    @State private var tab = Tab.create
    @State private var brief = ""
    @State private var exactCopy = ""
    @State private var images = ProjectImages()
    @State private var duration = 15.0
    @State private var ratio = HyperMotionFormat.AspectRatio.portrait
    @State private var connected = SceneCredentials.key() != nil
    @State private var panel: Panel?
    @State private var pendingCredentialAction: (() -> Void)?
    @State private var importingFiles = false
    @State private var pickingPhotos = false
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @FocusState private var editingPrompt: Bool
    @Namespace private var tabSelection
    @ScaledMetric(relativeTo: .largeTitle) private var headingSize = 48.0

    private enum Panel: String, Identifiable {
        case setup, duration, copy
        var id: Self { self }
    }

    var body: some View {
        GeometryReader { geometry in
            Group {
                if let project = studio.selection {
                    if project.state == .generating {
                        let (phase, progress) = studio.progress
                        StudioGenerationView(project: project, phase: phase, progress: progress,
                                             back: closeProject, cancel: studio.cancel)
                            .transition(screenTransition)
                    } else if let page = studio.page {
                        StudioResultView(project: project, page: page, audioFolder: studio.audioFolder(project.id),
                                         width: geometry.size.width, canRequestChanges: studio.activeID == nil, back: closeProject,
                                         delete: { studio.delete(project) },
                                         revise: { notes in withGeneration { studio.revise(notes, connection: connection) } },
                                         retry: { withGeneration { studio.retry(project, connection: connection) } })
                        .id(project.id)
                        .transition(screenTransition)
                    } else {
                        generationOutcome(project)
                            .transition(screenTransition)
                    }
                } else {
                    mainScreen
                        .transition(screenTransition)
                }
            }
            .animation(reduceMotion ? nil : StudioTheme.spring, value: studio.selectedID)
            .animation(reduceMotion ? nil : StudioTheme.spring, value: studio.selection?.state)
        }
        .background(StudioTheme.paper.ignoresSafeArea())
        .foregroundStyle(StudioTheme.ink)
        .tint(StudioTheme.ink)
        .preferredColorScheme(studio.selection?.state == .generating ? .dark : .light)
        .sheet(item: $panel, onDismiss: performPendingCredentialAction) { panel in
            switch panel {
            case .setup:
                StudioDevelopmentSettings(workspace: workspace, connected: connected) { value in
                    workspace = value
                    connected = true
                }
            case .duration:
                durationPanel
            case .copy:
                copyPanel
            }
        }
        .fileImporter(isPresented: $importingFiles, allowedContentTypes: [.image], allowsMultipleSelection: true,
                      onCompletion: images.importFiles)
        .photosPicker(isPresented: $pickingPhotos, selection: $selectedPhotos,
                      maxSelectionCount: max(1, images.remainingSlots), selectionBehavior: .ordered,
                      matching: .images, preferredItemEncoding: .current)
        .onChange(of: selectedPhotos) { _, selection in
            guard !selection.isEmpty else { return }
            images.importPhotos(selection)
            selectedPhotos = []
        }
        .alert("Flow Motion", isPresented: Binding(get: { studio.message != nil }, set: { if !$0 { studio.message = nil } })) {
            Button("OK", role: .cancel) { studio.message = nil }
        } message: {
            Text(studio.message ?? "")
        }
    }

    private var screenTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 14)).combined(with: .scale(scale: 0.98))
    }

    private var mainScreen: some View {
        VStack(spacing: 0) {
            Group {
                switch tab {
                case .create: createScreen
                case .projects: projectsScreen
                case .profile: profileScreen
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)

            if !editingPrompt { tabBar.transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(reduceMotion ? nil : StudioTheme.spring, value: editingPrompt)
    }

    private var createScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Image("FlowMotionWordmark")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 205)
                    .accessibilityLabel("Flow Motion")
                    .frame(minHeight: 42, alignment: .leading)
                    .padding(.top, 3)

                Text("Make ideas\nmove.")
                    .font(.system(size: headingSize, weight: .bold))
                    .tracking(-headingSize * 0.042)
                    .lineSpacing(-2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 12)

                composer

                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Recent generations")
                            .font(.title2.bold())
                            .tracking(-0.65)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 9)
                        if !studio.projects.isEmpty {
                            Button { changeTab(.projects) } label: {
                                Label("View all", systemImage: "arrow.up.right")
                                    .font(.subheadline.weight(.medium))
                                    .labelStyle(StudioTrailingIcon())
                            }
                            .foregroundStyle(StudioTheme.muted)
                            .buttonStyle(StudioPress())
                            .accessibilityLabel("View all projects")
                        }
                    }
                    if studio.projects.isEmpty {
                        emptyProjects("Motions you generate will appear here.")
                    } else {
                        projectGrid(Array(studio.projects.prefix(2)))
                    }
                }
            }
            .padding(.horizontal, 23)
            .padding(.bottom, 16)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 11) {
            ZStack(alignment: .topLeading) {
                if brief.isEmpty {
                    Text("Describe your motion video…")
                        .foregroundStyle(StudioTheme.muted)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .accessibilityHidden(true)
                }
                TextEditor(text: $brief)
                    .focused($editingPrompt)
                    .scrollContentBackground(.hidden)
                    .frame(height: 62)
                    .accessibilityLabel("Motion prompt")
            }
            .font(.body)

            if !images.attachments.isEmpty || !exactCopy.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(images.attachments) { attachment in
                            Button { images.removeAttachment(attachment.id) } label: {
                                StudioChip(title: String(attachment.name.prefix(16)), icon: "xmark")
                            }
                            .accessibilityLabel("Remove \(attachment.name)")
                            .buttonStyle(StudioPress())
                        }
                        if !exactCopy.isEmpty {
                            Button { panel = .copy } label: { StudioChip(title: "Exact copy", icon: "text.quote", selected: true) }
                                .buttonStyle(StudioPress())
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }

            if let message = images.message {
                Text(message).font(.footnote).foregroundStyle(StudioTheme.muted)
            }

            HStack(spacing: 8) {
                Menu {
                    Menu("Attach images", systemImage: "photo.on.rectangle") {
                        Button("Import from Photos", systemImage: "photo") {
                            editingPrompt = false
                            pickingPhotos = true
                        }
                        Button("Import from Files", systemImage: "folder") {
                            editingPrompt = false
                            importingFiles = true
                        }
                    }
                    .disabled(images.isImporting || images.remainingSlots == 0)
                    Button("Exact on-screen copy", systemImage: "text.quote") { panel = .copy }
                } label: { StudioChip(title: "", icon: "plus") }
                .accessibilityLabel("Add to your prompt")

                Button { panel = .duration } label: { StudioChip(title: "\(Int(duration)) sec") }
                    .buttonStyle(StudioPress())
                    .accessibilityLabel("Duration, \(Int(duration)) seconds")

                Menu {
                    ForEach(HyperMotionFormat.AspectRatio.allCases, id: \.self) { choice in
                        Button {
                            ratio = choice
                        } label: {
                            if ratio == choice { Label(choice.rawValue, systemImage: "checkmark") }
                            else { Text(choice.rawValue) }
                        }
                    }
                } label: { StudioChip(title: ratio.rawValue) }
                .accessibilityLabel("Aspect ratio, \(ratio.rawValue)")

                Spacer(minLength: 0)
                if editingPrompt {
                    Button("Done") { editingPrompt = false }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(StudioPress())
                }
            }

            Button(action: submitPrompt) {
                StudioPrimaryLabel(title: "Generate motion", icon: "sparkle")
            }
            .buttonStyle(StudioPress())
            .disabled(studio.activeID != nil || images.isImporting)
        }
        .padding(12)
        .background(.white, in: .rect(cornerRadius: 23))
        .overlay { RoundedRectangle(cornerRadius: 23).strokeBorder(StudioTheme.line, lineWidth: 1) }
    }

    private func submitPrompt() {
        let text = brief.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            editingPrompt = true
            return
        }
        editingPrompt = false
        withGeneration {
            studio.generate(.init(brief: text, exactCopy: exactCopy.isEmpty ? nil : exactCopy, attachments: images.attachments),
                            format: .init(aspectRatio: ratio, duration: Int(duration)), connection: connection)
            if studio.activeID != nil {
                brief = ""
                exactCopy = ""
                images.restoreAttachments([])
            }
        }
    }

    private var projectsScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Projects")
                    .font(.largeTitle.bold())
                    .tracking(-1.5)
                    .accessibilityAddTraits(.isHeader)
                if studio.projects.isEmpty {
                    emptyProjects("Your projects will appear here after you generate motion.")
                    Button { changeTab(.create) } label: {
                        StudioPrimaryLabel(title: "Create motion", icon: "arrow.up.right")
                    }
                    .buttonStyle(StudioPress())
                } else {
                    projectGrid(studio.projects)
                }
            }
            .padding(.horizontal, 23)
            .padding(.vertical, 16)
        }
    }

    private var profileScreen: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Profile").font(.largeTitle.bold()).tracking(-1.5).accessibilityAddTraits(.isHeader)
            Text("Profile is coming later.").foregroundStyle(StudioTheme.muted)
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 23)
        .padding(.top, 16)
    }

    private func emptyProjects(_ description: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "play.rectangle")
                .font(.title3.weight(.medium))
                .frame(width: 45, height: 45)
                .background(StudioTheme.lime, in: .rect(cornerRadius: 14))
                .accessibilityHidden(true)
            Text(description).font(.subheadline).foregroundStyle(StudioTheme.muted)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(StudioTheme.soft, in: .rect(cornerRadius: 17))
    }

    private func projectGrid(_ projects: [StudioProject]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 12, alignment: .top)], spacing: 18) {
            ForEach(projects) { project in
                Button {
                    editingPrompt = false
                    studio.open(project, connection: connection)
                } label: {
                    StudioProjectCard(project: project, thumbnail: studio.thumbnail(for: project))
                }
                .buttonStyle(StudioPress())
                .accessibilityIdentifier("Motion project \(project.title)")
            }
        }
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases, id: \.self) { item in
                Button { changeTab(item) } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.icon).font(.system(size: 18, weight: .semibold))
                            .frame(width: 48, height: 27)
                            .background {
                                if tab == item {
                                    Capsule().fill(StudioTheme.lime)
                                        .matchedGeometryEffect(id: "tab", in: tabSelection)
                                }
                            }
                        Text(item.rawValue).font(.caption.weight(tab == item ? .semibold : .regular))
                    }
                    .foregroundStyle(tab == item ? StudioTheme.ink : StudioTheme.muted)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(StudioPress())
                .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
        }
        .padding(.top, 5)
        .overlay(alignment: .top) { Rectangle().fill(StudioTheme.line).frame(height: 1) }
        .padding(.horizontal, 23)
        .background(StudioTheme.paper)
    }

    private func changeTab(_ next: Tab) {
        editingPrompt = false
        withAnimation(reduceMotion ? nil : StudioTheme.spring) { tab = next }
    }

    private func closeProject() {
        studio.close()
    }

    private func generationOutcome(_ project: StudioProject) -> some View {
        VStack(spacing: 0) {
            StudioHeader(title: "Generation", back: closeProject) {
                StudioDeleteProjectButton(title: project.title) { studio.delete(project) }
            }
            .padding(.horizontal, 23)
            ScrollView {
                VStack(spacing: 19) {
                    Image(systemName: project.state == .cancelled ? "pause" : "arrow.clockwise")
                        .font(.system(size: 40, weight: .medium))
                        .frame(width: 146, height: 146)
                        .background(StudioTheme.lime, in: .circle)
                        .accessibilityHidden(true)

                    Text(project.state == .cancelled ? "Generation cancelled" : "Generation paused")
                        .font(.system(.largeTitle, design: .default, weight: .bold))
                        .tracking(-1.5)
                        .multilineTextAlignment(.center)
                    if let error = project.error {
                        Text(error).font(.subheadline).foregroundStyle(StudioTheme.muted)
                            .multilineTextAlignment(.center)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text(project.revisionNotes == nil ? "Your prompt" : "Requested change")
                            .font(.caption.weight(.semibold))
                            .tracking(1.4)
                            .textCase(.uppercase)
                            .foregroundStyle(StudioTheme.muted)
                        Text(project.revisionNotes ?? project.brief)
                            .font(.body)
                            .lineLimit(5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(StudioTheme.soft, in: .rect(cornerRadius: 18))

                    Text("\(project.format.duration) seconds · \(project.format.aspectRatio.rawValue)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(StudioTheme.muted)

                    Button { withGeneration { studio.retry(project, connection: connection) } } label: {
                        StudioPrimaryLabel(title: "Retry", icon: "arrow.clockwise")
                    }
                    .buttonStyle(StudioPress())
                    .disabled(studio.activeID != nil)
                }
                .padding(.horizontal, 23)
                .padding(.top, 24)
                .padding(.bottom, 20)
            }
        }
    }

    private var durationPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Duration").font(.title2.bold())
                Spacer()
                Button("Done") { panel = nil }.fontWeight(.semibold)
            }
            Text("\(Int(duration)) seconds")
                .font(.largeTitle.bold().monospacedDigit())
                .contentTransition(.numericText())
            let range = HyperMotionFormat.durationRange
            Slider(value: $duration, in: Double(range.lowerBound)...Double(range.upperBound), step: 1)
                .accessibilityLabel("Duration")
                .accessibilityValue("\(Int(duration)) seconds")
            HStack {
                ForEach([6, 10, 15, 30, 40], id: \.self) { seconds in
                    Button { duration = Double(seconds) } label: {
                        StudioChip(title: "\(seconds)s", selected: Int(duration) == seconds)
                    }
                    .buttonStyle(StudioPress())
                }
            }
        }
        .padding(24)
        .presentationDetents([.height(230), .medium])
        .presentationBackground(StudioTheme.paper)
    }

    private var copyPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Exact on-screen copy").font(.title2.bold())
                Spacer()
                Button("Done") { panel = nil }.fontWeight(.semibold)
            }
            Text("Type the words you want viewers to see, including capitalization, punctuation, and line breaks.")
                .font(.subheadline)
                .foregroundStyle(StudioTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $exactCopy)
                .padding(8)
                .scrollContentBackground(.hidden)
                .background(.white, in: .rect(cornerRadius: 16))
                .accessibilityLabel("Exact on-screen copy")
        }
        .padding(24)
        .presentationDetents([.medium, .large])
        .presentationBackground(StudioTheme.paper)
    }

    private var connection: StudioConnection {
        if SceneAPI.editrrEndpoint == nil, connected, SceneAPI.isWorkspace(workspace) {
            return StudioConnection(provider: .qwen, workspace: workspace)
        }
        return StudioConnection(provider: .editrr, workspace: "")
    }

    private func withGeneration(_ work: @escaping () -> Void) {
        if SceneAPI.editrrEndpoint != nil || connection.provider == .qwen {
            work()
            return
        }
        #if DEBUG
        pendingCredentialAction = work
        panel = .setup
        #else
        studio.message = SceneError.generationUnavailable.localizedDescription
        #endif
    }

    private func performPendingCredentialAction() {
        let work = pendingCredentialAction
        pendingCredentialAction = nil
        if connected, SceneAPI.isWorkspace(workspace) { work?() }
    }
}

private struct StudioTrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.title
            configuration.icon.imageScale(.small)
        }
    }
}

private struct StudioProjectCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let project: StudioProject
    let thumbnail: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Color.clear
                .aspectRatio(1 / 1.04, contentMode: .fit)
                .background {
                    if project.state == .generating {
                        StudioLoader(kind: .thumbnail).accessibilityHidden(true)
                    } else if let thumbnail {
                        GeometryReader { geometry in
                            Image(uiImage: thumbnail)
                                .resizable()
                                .scaledToFill()
                                .frame(width: geometry.size.width, height: geometry.size.height)
                        }
                    } else {
                        LinearGradient(colors: [StudioTheme.lime, StudioTheme.accent], startPoint: .topLeading, endPoint: .bottomTrailing)
                        Image(systemName: project.compositionID != nil ? "waveform.path" : "arrow.clockwise")
                            .font(.system(size: 37, weight: .light))
                            .foregroundStyle(StudioTheme.ink)
                    }
                }
                .clipShape(.rect(cornerRadius: 16))
                .overlay(alignment: .topTrailing) {
                    Text(studioTime(Double(project.format.duration)))
                        .font(.caption.monospacedDigit().weight(.medium))
                        .padding(.vertical, 5)
                        .padding(.horizontal, 8)
                        .foregroundStyle(.white)
                        .background(.black.opacity(0.74), in: .rect(cornerRadius: 7))
                        .padding(8)
                }
                .overlay(alignment: .topLeading) {
                    if project.compositionID != nil && project.state != .generating {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .frame(width: 24, height: 24)
                            .foregroundStyle(.white)
                            .background(.black.opacity(0.72), in: .circle)
                            .padding(8)
                    }
                }
                .accessibilityHidden(true)

            Text(project.title)
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
            Text(metadata)
                .font(.caption)
                .foregroundStyle(StudioTheme.muted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .animation(reduceMotion ? nil : StudioTheme.spring, value: project.state)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: thumbnail != nil)
    }

    private var metadata: String {
        if project.state == .generating { return "Generating · \(project.format.aspectRatio.rawValue)" }
        if project.state == .cancelled { return "Cancelled · \(project.format.aspectRatio.rawValue)" }
        if project.state == .failed && project.compositionID == nil { return "Retry available · \(project.format.aspectRatio.rawValue)" }
        let date = Calendar.current.isDateInToday(project.createdAt) ? "Today" :
            project.createdAt.formatted(.dateTime.month(.abbreviated).day())
        return "\(date) · \(project.format.aspectRatio.rawValue)"
    }
}

func studioTime(_ time: Double) -> String {
    let total = Int(exactly: max(0, time.rounded(.down))) ?? 0
    return String(format: "%lld:%02lld", Int64(total / 60), Int64(total % 60))
}
