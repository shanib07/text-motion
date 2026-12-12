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
    @State private var hyperMotionProvider: SceneProvider
    @State private var hyperMotionAspectRatio = HyperMotionFormat.AspectRatio.portrait
    @State private var hyperMotionDuration = Double(HyperMotionFormat.defaultDuration)
    @State private var brief: String
    @State private var exactCopy: String
    @State private var images: ProjectImages
    @State private var stage = SceneStage.storyboard
    @State private var tab: Tab
    @State private var displayedBoardID: String?
    @State private var boardFailed = false
    @State private var reloadBoard = 0
    @State private var showingNotes = false
    @State private var hyperMotionRevisionPage: HyperMotionPage?
    @State private var promptDraft: PromptDraft?
    @State private var promptError: String?
    @State private var pasted = PastedHTMLPreview()
    @State private var audio = SceneAudioExport()
    @State private var hyperMotionAudio = HyperMotionAudio()
    @State private var hyperMotionPreviewError: String?
    @FocusState private var editing: Bool
    private let mode: Mode
    private let workspace: String

    init(project: ProjectModel, mode: Mode = .playground) {
        _provider = State(initialValue: project.usesSceneAPI ? project.sceneProvider : .nvidiaKimi)
        _hyperMotionProvider = State(initialValue: project.sceneProvider.supportsHyperMotion ? project.sceneProvider :
            (SceneCredentials.key(for: .xkiroQwen) != nil && !SceneAPI.isWorkspace(project.sceneWorkspace) ? .xkiroQwen : .qwen))
        _brief = State(initialValue: project.brief)
        _exactCopy = State(initialValue: project.exactCopy)
        _images = State(initialValue: ProjectImages(attachments: project.images.attachments))
        _tab = State(initialValue: mode == .create ? .answer : .input)
        self.mode = mode
        workspace = project.sceneWorkspace
    }

    private var tabs: [Tab] {
        switch stage {
        case .storyboard:
            (mode == .playground ? [.input] : []) + [.board, .request, .answer, .reasoning, .raw]
        case .animation:
            [.request, .answer, .reasoning, .raw, .html, .preview]
        case .hyperMotion:
            [.input, .request, .answer, .reasoning, .raw, .html, .preview]
        }
    }

    private var run: SceneRun? { workflow.run(for: stage) }
    private var hyperMotionFormat: HyperMotionFormat {
        HyperMotionFormat(aspectRatio: hyperMotionAspectRatio, duration: Int(hyperMotionDuration))
    }

    private var canReview: Bool {
        displayedBoardID != nil && displayedBoardID == workflow.boardPreview?.id && !workflow.isBusy
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Generation step", selection: Binding(get: { stage }, set: select)) {
                ForEach(mode == .playground ? SceneStage.allCases : [.storyboard, .animation], id: \.self) {
                    Text($0.rawValue).tag($0)
                }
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
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if stage == .hyperMotion {
                        HStack(spacing: 12) { inputActions }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(MotionTheme.background)
                    }
                }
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
            if editing || pasted.isEditing {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        editing = false
                        pasted.isEditing = false
                    }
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
                pasted.closePreview()
                if mode == .create && stage == .animation && tab == .answer { tab = .preview }
            }
        }
        .onChange(of: workflow.hyperMotionPage?.id) { _, id in
            hyperMotionPreviewError = nil
            if workflow.hyperMotionPage?.revisionOf == nil { hyperMotionAudio.reset() }
            if id != nil && stage == .hyperMotion { tab = .preview }
        }
        .sheet(item: $hyperMotionRevisionPage) { page in
            RevisionNotesView { notes in
                workflow.reviseHyperMotion(notes, displayedID: page.id)
                tab = .answer
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showingNotes) {
            RevisionNotesView { notes in
                guard let displayedBoardID else { return }
                workflow.revise(notes, displayedID: displayedBoardID)
                tab = .answer
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $promptDraft) { draft in
            PlaygroundPromptEditor(draft: draft) { prompt in
                try workflow.savePrompt(prompt, for: draft.stage)
            }
        }
        .alert("Request could not be prepared", isPresented: Binding(
            get: { promptError != nil }, set: { if !$0 { promptError = nil } }
        )) {
            Button("OK") { promptError = nil }
        } message: {
            Text(promptError ?? "")
        }
        .onDisappear(perform: workflow.cancel)
    }

    private func tokenUsage(for run: SceneRun) -> some View {
        let totals = workflow.tokenTotals(for: stage)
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
        pasted.isEditing = false
        let enteringHyperMotion = step == .hyperMotion && stage != .hyperMotion
        stage = step
        if enteringHyperMotion {
            tab = workflow.hyperMotionPage == nil ? .input : .preview
        } else if !tabs.contains(tab) {
            tab = step == .storyboard ? .board : .preview
        }
    }

    private var inputPanel: some View {
        Group {
            if stage == .hyperMotion {
                Picker("Model", selection: $hyperMotionProvider) {
                    ForEach(SceneProvider.allCases.filter(\.supportsHyperMotion)) { Text($0.name).tag($0) }
                }
                hyperMotionFormatControls
            } else {
                Picker("Model", selection: $provider) {
                    ForEach(SceneProvider.allCases.filter { $0 != .pairedMac }) { Text($0.name).tag($0) }
                }
            }
            Text("Creative brief").font(.headline)
            editor("Playground brief", value: $brief, height: 128)
            Text("Exact on-screen copy").font(.headline)
            editor("Playground exact copy", value: $exactCopy, height: 80)
            ProjectImagesView(images: images) { editing = false }
            if stage != .hyperMotion { inputActions }
        }
        .disabled(workflow.isBusy)
    }

    private var inputActions: some View {
        Group {
            Button("Inspect Request") {
                if stage == .hyperMotion { startHyperMotion(send: false) }
                else { startStoryboard(send: false) }
            }
            .buttonStyle(MotionButtonStyle(primary: false))
            Button(stage == .hyperMotion ? "Generate HyperMotion" : "Create Storyboard") {
                if stage == .hyperMotion { startHyperMotion(send: true) }
                else { startStoryboard(send: true) }
            }
            .buttonStyle(MotionButtonStyle())
            .disabled(brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .disabled(workflow.isBusy || images.isImporting)
    }

    private var hyperMotionFormatControls: some View {
        let range = HyperMotionFormat.durationRange
        return VStack(alignment: .leading, spacing: 8) {
            Text("Aspect ratio").font(.headline)
            Picker("Aspect ratio", selection: $hyperMotionAspectRatio) {
                ForEach(HyperMotionFormat.AspectRatio.allCases, id: \.self) { ratio in
                    Text(ratio.rawValue).tag(ratio)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("HyperMotion aspect ratio")

            HStack {
                Text("Duration").font(.headline)
                Spacer()
                Text("\(Int(hyperMotionDuration)) s").monospacedDigit()
            }
            Slider(value: $hyperMotionDuration, in: Double(range.lowerBound)...Double(range.upperBound), step: 1) {
                Text("Duration")
            } minimumValueLabel: {
                Text("\(range.lowerBound) s")
            } maximumValueLabel: {
                Text("\(range.upperBound) s")
            }
            .accessibilityIdentifier("HyperMotion duration")
            .accessibilityValue("\(Int(hyperMotionDuration)) seconds")
        }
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
                if let failure = workflow.storyboardRun?.error {
                    Text(failure).font(.footnote).foregroundStyle(.orange)
                    Button("Retry Revision") { retryStoryboard() }
                        .disabled(workflow.isBusy)
                    if workflow.storyboardRun?.offersBackup == true {
                        Button("Retry Revision with Step 5") { retryStoryboard(useBackup: true) }
                            .disabled(workflow.isBusy)
                    }
                }
                if let failure = workflow.animationRun?.error {
                    Text(failure).font(.footnote).foregroundStyle(.orange)
                }
                if workflow.scene == nil {
                    HStack(spacing: 8) {
                        Button("Request Changes") { showingNotes = true }
                            .buttonStyle(MotionButtonStyle(primary: false))
                        Button(workflow.animationRun?.buildRepair == nil ? "Approve & Build" : "Retry Build") { approve() }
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
                if mode == .playground {
                    Button("Edit Animation Request") {
                        select(.animation)
                        tab = .request
                        editPrompt()
                    }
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
                if stage == .hyperMotion, tab != .request,
                   run.hyperMotionRepair != nil || workflow.canRetryHyperMotionRevision && (run.error != nil || run.state == "Cancelled") {
                    hyperMotionSendButton(run)
                } else if stage == .animation, tab != .request || mode == .create, run.buildRepair != nil {
                    Button("Retry Build") {
                        workflow.retryBuild()
                        tab = .answer
                    }
                    .disabled(workflow.isBusy)
                } else if stage == .storyboard, tab != .board, (tab != .request || mode == .create),
                          run.storyboardRepair != nil {
                    Button(workflow.boardPreview == nil ? "Retry Storyboard" : "Retry Revision") { retryStoryboard() }
                        .disabled(workflow.isBusy)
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
            requestPanel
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
            if stage == .hyperMotion ? workflow.hyperMotionPage != nil : workflow.scene != nil {
                Button("Preview HTML", systemImage: "play.rectangle") {
                    pasted.closePreview()
                    tab = .preview
                }
                .buttonStyle(MotionButtonStyle(primary: false))
            }
            PlaygroundText(title: "Raw HTML", content: run?.html ?? "", copyLabel: "Copy HTML",
                           emptyMessage: "Complete HTML appears here after generation.")
        }
    }

    private var requestPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if stage == .hyperMotion, let run {
                if workflow.isHyperMotionRevision {
                    if workflow.canRetryHyperMotionRevision { hyperMotionSendButton(run) }
                } else if run.hyperMotionRepair == nil && workflow.hyperMotionRequestFormat != hyperMotionFormat {
                    Button("Inspect Updated Request") { startHyperMotion(send: false) }
                        .disabled(workflow.isBusy || images.isImporting)
                } else {
                    hyperMotionSendButton(run)
                }
            } else if mode == .playground && stage != .hyperMotion {
                HStack {
                    Button("Edit Prompt", systemImage: "pencil", action: editPrompt)
                        .disabled(workflow.isBusy || images.isImporting || (stage == .animation && !canReview))
                    Spacer()
                    if stage == .storyboard, run != nil {
                        Button("Send Storyboard") { retryStoryboard() }
                            .disabled(workflow.isBusy)
                    } else if stage == .animation, canReview {
                        Button(animationSendLabel) { approve() }
                    }
                }
                .font(.subheadline)
            }
            let draft = workflow.draftRequests[stage]
            if draft != nil { Text("Draft request").font(.caption).foregroundStyle(.secondary) }
            PlaygroundText(title: "Request", content: draft ?? run?.request ?? "", copyLabel: "Copy Request",
                           emptyMessage: emptyRequestMessage)
        }
    }

    private func hyperMotionSendButton(_ run: SceneRun) -> some View {
        let needsRepair = run.hyperMotionRepair != nil
        let label = needsRepair ? "Repair & Retry" : workflow.isHyperMotionRevision ? "Retry Changes" : "Generate HyperMotion"
        return Button(label) {
            workflow.sendHyperMotionRequest(repair: needsRepair)
            tab = .answer
        }
        .disabled(workflow.isBusy)
    }

    private var emptyRequestMessage: String {
        switch stage {
        case .storyboard: "Inspect or create a storyboard."
        case .animation: "Approve the storyboard to send the animation request."
        case .hyperMotion: "Inspect or generate a HyperMotion composition from Input."
        }
    }

    private var animationSendLabel: String {
        if run?.buildRepair != nil { return "Retry Build" }
        return workflow.scene == nil ? "Approve & Send Animation" : "Rebuild Animation"
    }

    private func editPrompt() {
        if stage == .storyboard, workflow.storyboardRun == nil {
            startStoryboard(send: false)
        }
        do {
            if let selection = try workflow.editPrompt(for: stage) {
                promptDraft = PromptDraft(stage: stage, text: selection.prompt, bundled: selection.bundled)
            }
        } catch {
            promptError = error.localizedDescription
        }
    }

    @ViewBuilder private var previewPanel: some View {
        if stage == .hyperMotion {
            if let page = workflow.hyperMotionPage {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        if let timeline = hyperMotionAudio.timeline {
                            let duration = timeline.duration.formatted(.number.precision(.fractionLength(0...2)))
                            Text(verbatim: "\(timeline.width) × \(timeline.height) · \(duration) s")
                                .font(.footnote).foregroundStyle(.secondary)
                                .accessibilityIdentifier("HyperMotion preview format")
                        }
                        Spacer()
                        Button("Request Changes", systemImage: "pencil") { hyperMotionRevisionPage = page }
                            .font(.subheadline)
                            .disabled(workflow.isBusy || hyperMotionAudio.activity != nil)
                    }
                    if let hyperMotionPreviewError {
                        Text(hyperMotionPreviewError).font(.footnote).foregroundStyle(.orange)
                    }
                    HyperMotionWebView(page: page, audio: hyperMotionAudio) { result in
                        guard workflow.hyperMotionPage?.id == page.id else { return }
                        if case .failure(let error) = result { hyperMotionPreviewError = error.localizedDescription }
                    }
                    .id(page.id)
                    .allowsHitTesting(hyperMotionAudio.progress == nil)
                    HyperMotionAudioView(audio: hyperMotionAudio)
                        .id(page.id)
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    runStatus
                    Text("Generate HyperMotion to preview the composition.")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
        } else if mode == .playground || workflow.scene != nil {
            PlaygroundPreview(scene: workflow.scene, audio: mode == .playground ? audio : nil,
                              fallbackSoundEvents: workflow.storyboardSoundEvents, pasted: pasted)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                runStatus
                Text("Approve the storyboard to preview the generated animation.")
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    private func startHyperMotion(send: Bool) {
        guard !images.isImporting else { return }
        editing = false
        tab = send ? .answer : .request
        let inputs = ProjectInputs(brief: brief, exactCopy: exactCopy.isEmpty ? nil : exactCopy, attachments: images.attachments)
        workflow.hyperMotion(inputs: inputs, provider: hyperMotionProvider, workspace: workspace,
                             format: hyperMotionFormat, send: send)
    }

    private func startStoryboard(send: Bool) {
        guard !images.isImporting else { return }
        editing = false
        stage = .storyboard
        tab = send ? .answer : .request
        let inputs = ProjectInputs(brief: brief, exactCopy: exactCopy.isEmpty ? nil : exactCopy, attachments: images.attachments)
        workflow.storyboard(inputs: inputs, provider: provider, workspace: workspace, send: send)
    }

    private func retryStoryboard(useBackup: Bool = false) {
        workflow.sendStoryboardRequest(useBackup: useBackup)
        tab = .answer
    }

    private func approve(useBackup: Bool = false) {
        guard let displayedBoardID, canReview else { return }
        workflow.approve(displayedID: displayedBoardID, useBackup: useBackup)
        stage = .animation
        tab = .answer
    }
}

private struct PromptDraft: Identifiable {
    let stage: SceneStage
    let text: String
    let bundled: String
    var id: SceneStage { stage }
}

private struct PlaygroundPromptEditor: View {
    @Environment(\.dismiss) private var dismiss
    let draft: PromptDraft
    let onSave: (String?) throws -> Void
    @State private var text: String
    @State private var error: String?

    init(draft: PromptDraft, onSave: @escaping (String?) throws -> Void) {
        self.draft = draft
        self.onSave = onSave
        _text = State(initialValue: draft.text)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text(draft.stage == .storyboard
                     ? "The app adds your brief, exact copy and attachments."
                     : "The app adds your brief, attachments and approved storyboard.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                TextEditor(text: $text)
                    .font(.system(.body, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(MotionTheme.panel, in: .rect(cornerRadius: 12))
                    .accessibilityLabel("System prompt")
                    .accessibilityIdentifier("Playground system prompt")
                Button("Reset to Default") { text = draft.bundled }
                    .disabled(text == draft.bundled)
                if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
            }
            .padding()
            .background(MotionTheme.background.ignoresSafeArea())
            .navigationTitle("\(draft.stage.rawValue) Prompt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: dismiss.callAsFunction) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save Prompt") { save() }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save() {
        do {
            try onSave(text == draft.bundled ? nil : text)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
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
