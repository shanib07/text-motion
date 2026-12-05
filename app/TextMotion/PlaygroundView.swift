import SwiftUI
import UIKit

struct PlaygroundView: View {
    private enum Tab: String, CaseIterable {
        case input = "Input", request = "Request", answer = "Answer", raw = "Raw", html = "HTML", preview = "Preview"
    }

    @State private var provider: SceneProvider
    @State private var brief: String
    @State private var exactCopy: String
    @State private var tab = Tab.input
    @State private var requestText = ""
    @State private var trace = PlaygroundTrace()
    @State private var task: Task<Void, Never>?
    @State private var sentInputs: ProjectInputs?
    @State private var pastedHTML = ""
    @State private var previewArtifact: HTMLArtifact?
    @State private var previewError: String?
    @FocusState private var editing: Bool
    private let workspace: String
    private let attachments: [ProjectAttachment]

    init(project: ProjectModel) {
        _provider = State(initialValue: project.usesSceneAPI ? project.sceneProvider : .nvidiaKimi)
        _brief = State(initialValue: project.brief)
        _exactCopy = State(initialValue: project.exactCopy)
        workspace = project.sceneWorkspace
        attachments = project.attachments
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Playground panel", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            if tab == .input {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        inputPanel
                    }
                    .padding(16)
                }
                .scrollDismissesKeyboard(.interactively)
            } else if tab == .preview {
                previewPanel.padding(16)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    runStatus
                    outputPanel.id(tab)
                    Spacer(minLength: 0)
                }
                .padding(16)
            }
        }
        .background(MotionTheme.background.ignoresSafeArea())
        .navigationTitle("Playground")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if editing {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { editing = false }
                }
            } else if task != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel Request") { task?.cancel() }
                }
            }
        }
        .onDisappear { task?.cancel() }
    }

    private var inputPanel: some View {
        Group {
            Picker("Model", selection: $provider) {
                ForEach(SceneProvider.allCases.filter { $0 != .pairedMac }) { Text($0.name).tag($0) }
            }
            Text(provider.usesNVIDIA ? "Answer and raw events update as NVIDIA sends them." : "Answer and raw JSON appear when the provider finishes.")
                .font(.footnote).foregroundStyle(.secondary)
            Text("Creative brief").font(.headline)
            editor("Playground brief", value: $brief, height: 128)
            Text("Exact on-screen copy").font(.headline)
            editor("Playground exact copy", value: $exactCopy, height: 80)
            if !attachments.isEmpty {
                Text("Reference images from Create").font(.headline)
                ForEach(attachments) { Text(verbatim: $0.name).font(.footnote) }
            }
            Button("Inspect Request") { prepare(send: false) }
                .buttonStyle(MotionButtonStyle(primary: false))
            Button("Send Request") { prepare(send: true) }
                .buttonStyle(MotionButtonStyle())
        }
        .disabled(task != nil)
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

    private var runStatus: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let model = trace.model {
                Text(model).font(.headline)
                if let started = trace.started {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text("\(trace.state) · \(PlaygroundTrace.time((trace.ended ?? context.date).timeIntervalSince(started)))")
                    }
                } else {
                    Text("Prepared request")
                }
                if let http = trace.http { Text(http).textSelection(.enabled) }
                if let firstResponse = trace.firstResponse { Text("First response · \(PlaygroundTrace.time(firstResponse))") }
                if let firstAnswer = trace.firstAnswer { Text("First answer · \(PlaygroundTrace.time(firstAnswer))") }
                if let finish = trace.finish { Text("Finish reason · \(finish)") }
                if trace.streamDone { Text("[DONE] received") }
            }
            if let error = trace.error {
                Text(error).foregroundStyle(.orange).textSelection(.enabled)
                    .accessibilityIdentifier("Playground error")
            }
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var outputPanel: some View {
        switch tab {
        case .input, .preview:
            EmptyView()
        case .request:
            PlaygroundText(title: "Request", content: requestText, copyLabel: "Copy Request",
                           emptyMessage: "Inspect or send a request from Input.")
        case .answer:
            PlaygroundText(title: "Model answer", content: trace.answer, copyLabel: "Copy Answer",
                           emptyMessage: "No answer content received.", live: task != nil)
        case .raw:
            PlaygroundText(title: "Provider response", content: trace.wire, copyLabel: "Copy Response",
                           emptyMessage: "No response body received.", live: task != nil)
        case .html:
            if !trace.html.isEmpty {
                Button("Preview HTML", systemImage: "play.rectangle") { openGeneratedPreview() }
                    .buttonStyle(MotionButtonStyle(primary: false))
            }
            PlaygroundText(title: "Raw HTML", content: trace.html, copyLabel: "Copy HTML",
                           emptyMessage: trace.htmlError ?? "A complete HTML document will appear here after the response ends.")
        }
    }

    @ViewBuilder private var previewPanel: some View {
        if let previewArtifact {
            VStack(spacing: 12) {
                HStack {
                    Text(previewArtifact.kind == .scene ? "Generated HTML" : "Pasted HTML").font(.headline)
                    Spacer()
                    Button("Change HTML") { self.previewArtifact = nil }
                }
                if previewArtifact.kind == .scene {
                    ScenePlayerView(artifact: previewArtifact)
                } else {
                    PastedHTMLPlayer(artifact: previewArtifact)
                }
            }
            .id(previewArtifact.id)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !trace.html.isEmpty {
                        Button("Preview Generated HTML", systemImage: "play.rectangle") { openGeneratedPreview() }
                            .buttonStyle(MotionButtonStyle(primary: false))
                    }
                    HStack {
                        Text("Pasted HTML").font(.headline)
                        Spacer()
                        PasteButton(payloadType: String.self) { values in
                            if let html = values.first { pastedHTML = html }
                        }
                    }
                    editor("Pasted HTML source", value: $pastedHTML, height: 210)
                    Button("Play Pasted HTML") { openPreview { try FullScenePage.pastedPreview(pastedHTML) } }
                        .buttonStyle(MotionButtonStyle())
                        .disabled(pastedHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let previewError {
                        Text(previewError).font(.footnote).foregroundStyle(.orange)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private func openGeneratedPreview() {
        guard let sentInputs else { return }
        openPreview { try FullScenePage.scenePreview(trace.html, inputs: sentInputs) }
    }

    private func openPreview(_ load: () throws -> HTMLArtifact) {
        editing = false
        tab = .preview
        previewError = nil
        do {
            previewArtifact = try load()
        } catch {
            previewArtifact = nil
            previewError = error.localizedDescription
        }
    }

    private func prepare(send: Bool) {
        guard task == nil else { return }
        editing = false
        requestText = ""
        trace = PlaygroundTrace(model: provider.name)
        sentInputs = nil
        tab = .request
        guard !brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            trace.error = "Enter a creative brief in Input."
            return
        }
        let inputs = ProjectInputs(brief: brief, exactCopy: exactCopy.isEmpty ? nil : exactCopy, attachments: attachments)
        do {
            let request = try SceneAPI().makeRequest(inputs, provider: provider, workspace: workspace)
            requestText = request.inspectionText
            guard send else { return }
            guard let key = SceneCredentials.key(for: provider) else {
                trace.error = "Add a key for \(provider.name) in Create → AI Provider."
                return
            }
            sentInputs = inputs
            tab = .answer
            task = Task { await receive(request, key: key) }
        } catch {
            trace.error = error.localizedDescription
        }
    }

    private func receive(_ request: SceneRequest, key: String) async {
        var current = trace
        let started = Date.now
        var update: Task<Void, Never>?
        current.started = started
        current.state = "Waiting for response"
        trace = current
        defer {
            update?.cancel()
            current.ended = .now
            trace = current
            task = nil
        }
        do {
            let source = try await SceneAPI().generate(request, key: key) { event in
                current.record(event, elapsed: Date.now.timeIntervalSince(started), key: key)
                guard update == nil else { return }
                update = Task { @MainActor in
                    do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                    trace = current
                    update = nil
                }
            }
            current.answer = redact(source, key: key)
            current.state = "Response received"
        } catch {
            current.state = Task.isCancelled ? "Cancelled" : "Request failed"
            if !Task.isCancelled {
                current.error = redact(error.localizedDescription, key: key)
            }
        }
        current.answer = redact(current.answer, key: key)
        if !current.answer.isEmpty {
            do {
                current.html = try FullScenePage.extractHTML(current.answer)
                if !Task.isCancelled && current.error == nil { current.state = "HTML received" }
            } catch {
                current.htmlError = error.localizedDescription
                if current.error == nil && !Task.isCancelled { current.state = "Incomplete HTML" }
            }
        } else if current.error != nil {
            current.htmlError = "The request ended before any HTML arrived."
        }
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

private struct PlaygroundTrace {
    var model: String?
    var started: Date?
    var ended: Date?
    var state = ""
    var http: String?
    var firstResponse: TimeInterval?
    var firstAnswer: TimeInterval?
    var finish: String?
    var streamDone = false
    var answer = ""
    var wire = ""
    var html = ""
    var error: String?
    var htmlError: String?
    private var wireLimited = false

    mutating func record(_ event: SceneResponseEvent, elapsed: TimeInterval, key: String) {
        switch event {
        case .headers(let status, let contentType, let requestID):
            state = "Receiving response"
            http = ["HTTP \(status)", contentType, requestID.map { "Request ID \($0)" }]
                .compactMap { $0 }.map { redact($0, key: key) }.joined(separator: " · ")
            firstResponse = elapsed
        case .wire(let text):
            guard !wireLimited else { return }
            let limit = 16 * 1024 * 1024 - wire.utf8.count
            let safe = redact(text, key: key)
            if safe.utf8.count <= limit {
                wire += safe
            } else {
                wire += String(decoding: safe.utf8.prefix(limit), as: UTF8.self)
                wire += "\n[Response log limited to 16 MiB]"
                wireLimited = true
            }
        case .answer(let fragment):
            guard !fragment.isEmpty else { return }
            if firstAnswer == nil { firstAnswer = elapsed }
            state = "Receiving answer"
            answer += redact(fragment, key: key)
        case .finish(let reason):
            finish = redact(reason, key: key)
        case .streamDone:
            streamDone = true
        }
    }

    static func time(_ seconds: TimeInterval) -> String {
        String(format: "%.1f s", max(0, seconds))
    }
}

private func redact(_ text: String, key: String) -> String {
    key.isEmpty ? text : text.replacingOccurrences(of: key, with: "[redacted]")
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
