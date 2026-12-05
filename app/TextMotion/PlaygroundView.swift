import SwiftUI
import UIKit

struct PlaygroundView: View {
    enum Mode { case create, playground }

    private enum Tab: String {
        case input = "Input", board = "Board", request = "Request", answer = "Answer"
        case reasoning = "Reasoning", raw = "Raw", html = "HTML", preview = "Preview"
    }

    @State private var workflow = SceneWorkflow()
    @State private var provider: SceneProvider
    @State private var brief: String
    @State private var exactCopy: String
    @State private var stage = SceneStage.storyboard
    @State private var tab: Tab
    @State private var displayedBoardID: String?
    @State private var boardFailed = false
    @State private var reloadBoard = 0
    @State private var showingNotes = false
    @State private var pastedHTML = ""
    @State private var pastedArtifact: HTMLArtifact?
    @State private var previewError: String?
    @FocusState private var editing: Bool
    private let mode: Mode
    private let workspace: String
    private let attachments: [ProjectAttachment]

    init(project: ProjectModel, mode: Mode = .playground) {
        _provider = State(initialValue: project.usesSceneAPI ? project.sceneProvider : .nvidiaKimi)
        _brief = State(initialValue: project.brief)
        _exactCopy = State(initialValue: project.exactCopy)
        _tab = State(initialValue: mode == .create ? .answer : .input)
        self.mode = mode
        workspace = project.sceneWorkspace
        attachments = project.attachments
    }

    private var tabs: [Tab] {
        switch stage {
        case .storyboard:
            (mode == .playground ? [.input] : []) + [.board, .request, .answer, .reasoning, .raw]
        case .animation:
            [.request, .answer, .reasoning, .raw, .html, .preview]
        }
    }

    private var run: SceneRun? { workflow.run(for: stage) }
    private var canReview: Bool {
        displayedBoardID != nil && displayedBoardID == workflow.boardPreview?.id && !workflow.isBusy
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Generation step", selection: Binding(get: { stage }, set: select)) {
                ForEach(SceneStage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("Generation step")
            .padding(.horizontal, 16)
            .padding(.top, 8)

            Picker("Run panel", selection: $tab) {
                ForEach(tabs, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("Run panel")
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            if tab != .input, let run, run.started != nil {
                tokenUsage(for: run)
                    .padding(.horizontal, 16)
            }

            switch tab {
            case .input:
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) { inputPanel }
                        .padding(16)
                }
                .scrollDismissesKeyboard(.interactively)
            case .board:
                boardPanel.padding(16)
            case .preview:
                previewPanel.padding(16)
            default:
                VStack(alignment: .leading, spacing: 12) {
                    runStatus
                    outputPanel.id("\(stage.rawValue)/\(tab.rawValue)")
                    Spacer(minLength: 0)
                }
                .padding(16)
            }
        }
        .background(MotionTheme.background.ignoresSafeArea())
        .navigationTitle(mode == .create ? stage.rawValue : "Playground")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if editing {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { editing = false }
                }
            } else if workflow.isBusy {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel Request", action: workflow.cancel)
                }
            }
        }
        .task {
            if mode == .create && workflow.storyboardRun == nil { startStoryboard(send: true) }
        }
        .onChange(of: workflow.boardPreview?.id) { _, id in
            if id != nil && stage == .storyboard && tab == .answer { tab = .board }
        }
        .onChange(of: workflow.scene?.artifact.id) { _, id in
            if id != nil {
                pastedArtifact = nil
                if mode == .create && stage == .animation && tab == .answer { tab = .preview }
            }
        }
        .sheet(isPresented: $showingNotes) {
            RevisionNotesView { notes in
                guard let displayedBoardID else { return }
                workflow.revise(notes, displayedID: displayedBoardID)
                tab = .answer
            }
            .presentationDetents([.medium, .large])
        }
        .onDisappear(perform: workflow.cancel)
    }

    private func tokenUsage(for run: SceneRun) -> some View {
        let totals = workflow.tokenTotals
        return VStack(alignment: .leading, spacing: 3) {
            if let usage = run.usage {
                let summary = [usage.input.map { "\($0.formatted()) input" },
                               usage.output.map { "\($0.formatted()) output" },
                               usage.total.map { "\($0.formatted()) total" }]
                    .compactMap { $0 }.joined(separator: " · ")
                if !summary.isEmpty {
                    Text("Tokens · \(summary)")
                        .accessibilityIdentifier("Request token usage")
                }
                let details = [usage.reasoning.map { "\($0.formatted()) reasoning included in output" },
                               usage.cachedInput.map { "\($0.formatted()) cached input" }]
                    .compactMap { $0 }.joined(separator: " · ")
                if !details.isEmpty {
                    Text(details).foregroundStyle(.secondary)
                        .accessibilityIdentifier("Request token details")
                }
            } else {
                Text(run.ended == nil ? "Waiting for token usage…" : "Token usage unavailable for this request.")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("Request token usage")
            }
            if totals.requests > 1, totals.reportedRequests > 0 {
                let coverage = totals.reportedRequests == totals.requests
                    ? "\(totals.requests) requests" : "\(totals.reportedRequests) of \(totals.requests) requests reported"
                Text("Generation total · \(totals.tokens.formatted()) tokens · \(coverage)")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("Generation token total")
            }
        }
        .font(.caption.monospacedDigit())
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(MotionTheme.panel, in: .rect(cornerRadius: 9))
    }

    private func select(_ step: SceneStage) {
        editing = false
        stage = step
        if !tabs.contains(tab) { tab = step == .storyboard ? .board : .preview }
    }

    private var inputPanel: some View {
        Group {
            Picker("Model", selection: $provider) {
                ForEach(SceneProvider.allCases.filter { $0 != .pairedMac }) { Text($0.name).tag($0) }
            }
            Text("Creative brief").font(.headline)
            editor("Playground brief", value: $brief, height: 128)
            Text("Exact on-screen copy").font(.headline)
            editor("Playground exact copy", value: $exactCopy, height: 80)
            if !attachments.isEmpty {
                Text("Reference images from Create").font(.headline)
                ForEach(attachments) { Text(verbatim: $0.name).font(.footnote) }
            }
            Button("Inspect Request") { startStoryboard(send: false) }
                .buttonStyle(MotionButtonStyle(primary: false))
            Button("Create Storyboard") { startStoryboard(send: true) }
                .buttonStyle(MotionButtonStyle())
                .disabled(brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .disabled(workflow.isBusy)
    }

    private func editor(_ label: String, value: Binding<String>, height: CGFloat) -> some View {
        TextEditor(text: value)
            .focused($editing)
            .scrollContentBackground(.hidden)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(8)
            .frame(height: height)
            .background(MotionTheme.panel, in: .rect(cornerRadius: 12))
            .accessibilityLabel(label)
            .accessibilityIdentifier(label)
    }

    @ViewBuilder private var boardPanel: some View {
        if let artifact = workflow.boardPreview {
            VStack(spacing: 12) {
                HStack {
                    Text("Revision \(workflow.revision)")
                        .font(.caption.monospacedDigit())
                        .accessibilityIdentifier("Storyboard revision")
                    Spacer()
                    if workflow.scene != nil {
                        Button("Open Preview") {
                            stage = .animation
                            tab = .preview
                        }
                    }
                }
                ArtifactWebView(artifact: artifact) { result in
                    guard workflow.boardPreview?.id == artifact.id else { return }
                    boardFailed = result == .failed
                    displayedBoardID = result == .ready ? artifact.id : nil
                }
                .id("\(artifact.id)/\(reloadBoard)")
                if boardFailed {
                    Button("Reload Storyboard") { reloadBoard += 1 }
                }
                if let failure = workflow.animationRun?.error {
                    Text(failure).font(.footnote).foregroundStyle(.orange)
                }
                if workflow.scene == nil {
                    HStack(spacing: 8) {
                        Button("Request Changes") { showingNotes = true }
                            .buttonStyle(MotionButtonStyle(primary: false))
                        Button("Approve & Build") { approve() }
                            .buttonStyle(MotionButtonStyle())
                    }
                    .disabled(!canReview)
                    if workflow.animationRun?.offersBackup == true {
                        Button("Build with Step 5") { approve(useBackup: true) }
                            .disabled(!canReview)
                    }
                } else {
                    Button("Request Changes") { showingNotes = true }
                        .buttonStyle(MotionButtonStyle(primary: false))
                        .disabled(!canReview)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                runStatus
                if workflow.activeStage == .storyboard {
                    ProgressView("Creating storyboard…")
                } else if workflow.storyboardRun != nil {
                    Button("Generate Storyboard") { retryStoryboard() }
                        .buttonStyle(MotionButtonStyle())
                    if workflow.storyboardRun?.offersBackup == true {
                        Button("Try Storyboard with Step 5") { retryStoryboard(useBackup: true) }
                    }
                } else {
                    Text("Create a storyboard to review its shots here.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
    }

    @ViewBuilder private var runStatus: some View {
        if let run {
            VStack(alignment: .leading, spacing: 5) {
                Text(run.model).font(.headline)
                if let started = run.started {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text("\(run.state) · \(SceneRun.time((run.ended ?? context.date).timeIntervalSince(started)))")
                    }
                } else {
                    Text(run.state)
                }
                if let http = run.http { Text(http).textSelection(.enabled) }
                if let firstResponse = run.firstResponse { Text("First response · \(SceneRun.time(firstResponse))") }
                if let firstReasoning = run.firstReasoning { Text("First reasoning · \(SceneRun.time(firstReasoning))") }
                if let firstAnswer = run.firstAnswer { Text("First answer · \(SceneRun.time(firstAnswer))") }
                if let finish = run.finish { Text("Finish reason · \(finish)") }
                if run.streamDone { Text("[DONE] received") }
                if let error = run.error {
                    Text(error).foregroundStyle(.orange).textSelection(.enabled)
                        .accessibilityIdentifier("Playground error")
                }
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var outputPanel: some View {
        let live = workflow.activeStage == stage
        switch tab {
        case .input, .board, .preview:
            EmptyView()
        case .request:
            PlaygroundText(title: "Request", content: run?.request ?? "", copyLabel: "Copy Request",
                           emptyMessage: stage == .storyboard ? "Inspect or create a storyboard." : "Approve the storyboard to send the animation request.")
        case .answer:
            PlaygroundText(title: "Model answer", content: run?.answer ?? "", copyLabel: "Copy Answer",
                           emptyMessage: "No answer content received.", live: live)
        case .reasoning:
            PlaygroundText(title: "Provider reasoning", content: run?.reasoning ?? "", copyLabel: "Copy Reasoning",
                           emptyMessage: "No reasoning content received from this provider.", live: live)
        case .raw:
            PlaygroundText(title: "Provider response", content: run?.wire ?? "", copyLabel: "Copy Response",
                           emptyMessage: "No response body received.", live: live)
        case .html:
            if workflow.scene != nil {
                Button("Preview HTML", systemImage: "play.rectangle") {
                    pastedArtifact = nil
                    tab = .preview
                }
                .buttonStyle(MotionButtonStyle(primary: false))
            }
            PlaygroundText(title: "Raw HTML", content: run?.html ?? "", copyLabel: "Copy HTML",
                           emptyMessage: "Complete HTML appears here after the animation response.")
        }
    }

    @ViewBuilder private var previewPanel: some View {
        if let pastedArtifact {
            VStack(spacing: 12) {
                HStack {
                    Text("Pasted HTML").font(.headline)
                    Spacer()
                    Button("Change HTML") { self.pastedArtifact = nil }
                }
                PastedHTMLPlayer(artifact: pastedArtifact)
            }
            .id(pastedArtifact.id)
        } else if let scene = workflow.scene {
            VStack(spacing: 12) {
                ScenePlayerView(artifact: scene.artifact)
                ShareLink(item: scene.file) { Label("Share HTML", systemImage: "square.and.arrow.up") }
                    .buttonStyle(MotionButtonStyle())
                if mode == .playground {
                    DisclosureGroup("Preview pasted HTML") { pasteInputs }
                }
            }
            .id(scene.artifact.id)
        } else if mode == .playground {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Approve the storyboard to preview the generated animation.")
                        .font(.footnote).foregroundStyle(.secondary)
                    pasteInputs
                }
            }
            .scrollDismissesKeyboard(.interactively)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                runStatus
                Text("Approve the storyboard to preview the generated animation.")
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    private var pasteInputs: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Pasted HTML").font(.headline)
                Spacer()
                PasteButton(payloadType: String.self) { values in
                    if let html = values.first { pastedHTML = html }
                }
            }
            editor("Pasted HTML source", value: $pastedHTML, height: 180)
            Button("Play Pasted HTML") {
                editing = false
                previewError = nil
                do { pastedArtifact = try FullScenePage.pastedPreview(pastedHTML) }
                catch { previewError = error.localizedDescription }
            }
            .buttonStyle(MotionButtonStyle())
            .disabled(pastedHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let previewError { Text(previewError).font(.footnote).foregroundStyle(.orange) }
        }
    }

    private func startStoryboard(send: Bool) {
        editing = false
        stage = .storyboard
        tab = send ? .answer : .request
        let inputs = ProjectInputs(brief: brief, exactCopy: exactCopy.isEmpty ? nil : exactCopy, attachments: attachments)
        workflow.storyboard(inputs: inputs, provider: provider, workspace: workspace, send: send)
    }

    private func retryStoryboard(useBackup: Bool = false) {
        workflow.retryStoryboard(useBackup: useBackup)
        tab = .answer
    }

    private func approve(useBackup: Bool = false) {
        guard let displayedBoardID, canReview else { return }
        workflow.approve(displayedID: displayedBoardID, useBackup: useBackup)
        stage = .animation
        tab = .answer
    }
}

private struct PastedHTMLPlayer: View {
    let artifact: HTMLArtifact
    @State private var state: ArtifactWebView.State?
    @State private var reload = 0

    var body: some View {
        ZStack {
            ArtifactWebView(artifact: artifact) { state = $0 }
                .id(reload)
            if state == nil { ProgressView("Loading HTML…") }
            if state == .failed { Text("The HTML preview could not load.") }
        }
        .frame(maxHeight: .infinity)
        .background(MotionTheme.panel)
        .clipShape(.rect(cornerRadius: 14))
        Button("Replay Preview", systemImage: "arrow.counterclockwise") {
            state = nil
            reload += 1
        }
        .buttonStyle(MotionButtonStyle(primary: false))
    }
}

private struct PlaygroundText: View {
    let title: String
    let content: String
    let copyLabel: String
    let emptyMessage: String
    var live = false
    @State private var offset = 0
    @State private var didCopy = false
    @State private var follow = true

    var body: some View {
        let following = live && follow
        let start = following
            ? content.index(content.endIndex, offsetBy: -4_000, limitedBy: content.startIndex) ?? content.startIndex
            : content.index(content.startIndex, offsetBy: offset, limitedBy: content.endIndex) ?? content.endIndex
        let end = following ? content.endIndex
            : content.index(start, offsetBy: 24_000, limitedBy: content.endIndex) ?? content.endIndex
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                if !content.isEmpty {
                    Button(didCopy ? "Copied" : copyLabel) {
                        UIPasteboard.general.string = content
                        didCopy = true
                    }
                    .accessibilityIdentifier(copyLabel)
                }
            }
            if content.isEmpty {
                Text(emptyMessage).font(.subheadline).foregroundStyle(.secondary)
            } else {
                if live {
                    Toggle("Follow live output", isOn: $follow).font(.footnote)
                }
                if !following && (offset > 0 || end < content.endIndex) {
                    HStack {
                        Button("Previous") { offset = max(0, offset - 24_000) }.disabled(offset == 0)
                        Spacer()
                        Text("Page \(offset / 24_000 + 1)").foregroundStyle(.secondary)
                        Spacer()
                        Button("Next") { offset += 24_000 }.disabled(end == content.endIndex)
                    }
                    .font(.footnote)
                }
                ScrollViewReader { scroll in
                    ScrollView {
                        Color.clear.frame(height: 0).id("start")
                        Text(verbatim: String(content[start..<end]))
                            .font(.system(.footnote, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .accessibilityIdentifier("\(title) source")
                        Color.clear.frame(height: 1).id("end")
                    }
                    .background(MotionTheme.panel, in: .rect(cornerRadius: 12))
                    .defaultScrollAnchor(following ? .bottom : .top)
                    .onChange(of: content.utf8.count) {
                        didCopy = false
                        if following { scroll.scrollTo("end", anchor: .bottom) }
                    }
                    .onChange(of: following) { scroll.scrollTo(following ? "end" : "start") }
                    .onChange(of: offset) { scroll.scrollTo("start") }
                }
            }
        }
    }
}
