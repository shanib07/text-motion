import Foundation
import Observation

enum SceneStage: String, CaseIterable {
    case storyboard = "Storyboard"
    case animation = "Animation"
}

@MainActor
@Observable
final class SceneWorkflow {
    private struct RequestContext {
        let inputs: ProjectInputs
        let provider: SceneProvider
        let workspace: String

        var nvidiaBackup: Self {
            Self(inputs: inputs, provider: .nvidiaStep, workspace: workspace)
        }
    }

    private(set) var storyboardRun: SceneRun?
    private(set) var animationRun: SceneRun?
    private(set) var boardPreview: HTMLArtifact?
    private(set) var scene: FullScenePage.PreparedScene?
    private(set) var revision = 0
    private(set) var activeStage: SceneStage?
    private(set) var tokenTotals = SceneTokenTotals()
    @ObservationIgnored private var context: RequestContext?
    @ObservationIgnored private var board: SceneStoryboard?
    @ObservationIgnored private var storyboardGeneration = SceneGeneration.storyboard
    @ObservationIgnored private var task: Task<Void, Never>?

    var isBusy: Bool { activeStage != nil }

    var storyboardSoundEvents: [SceneSound.Event] {
        board?.shots.map { SceneSound.Event(t: $0.start, name: "shot", sound: nil) } ?? []
    }

    func run(for stage: SceneStage) -> SceneRun? {
        stage == .storyboard ? storyboardRun : animationRun
    }

    func storyboard(inputs: ProjectInputs, provider: SceneProvider, workspace: String, send: Bool = true) {
        guard !isBusy else { return }
        let context = RequestContext(inputs: inputs, provider: provider, workspace: workspace)
        self.context = context
        storyboardGeneration = .storyboard
        revision = 0
        tokenTotals = SceneTokenTotals()
        clearBoard()
        perform(.storyboard, generation: .storyboard, context: context, send: send)
    }

    func retryStoryboard(useBackup: Bool = false) {
        guard !isBusy, boardPreview == nil, let context else { return }
        guard !useBackup || storyboardRun?.offersBackup == true else { return }
        let selected = useBackup ? context.nvidiaBackup : context
        self.context = selected
        perform(.storyboard, generation: storyboardGeneration, context: selected)
    }

    func revise(_ notes: String, displayedID: String) {
        guard !isBusy, boardPreview?.id == displayedID, let board, let context else { return }
        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !notes.isEmpty else { return }
        storyboardGeneration = .revision(board, notes: notes)
        clearBoard()
        perform(.storyboard, generation: storyboardGeneration, context: context)
    }

    func approve(displayedID: String, useBackup: Bool = false) {
        guard !isBusy, scene == nil, boardPreview?.id == displayedID, let board, let context else { return }
        guard !useBackup || animationRun?.offersBackup == true else { return }
        let repair = animationRun?.buildRepair
        perform(.animation, generation: .animation(approved: board, repair: repair),
                context: useBackup ? context.nvidiaBackup : context)
    }

    func retryBuild() {
        guard animationRun?.buildRepair != nil, let id = boardPreview?.id else { return }
        approve(displayedID: id)
    }

    func cancel() { task?.cancel() }

    private func clearBoard() {
        board = nil
        boardPreview = nil
        animationRun = nil
        scene = nil
    }

    private func perform(_ stage: SceneStage, generation: SceneGeneration, context: RequestContext, send: Bool = true) {
        var run = SceneRun(model: context.provider.name)
        do {
            guard !context.inputs.brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                run.error = "Enter a creative brief to create a storyboard."
                set(run, for: stage)
                return
            }
            let request = try SceneAPI().makeRequest(context.inputs, provider: context.provider,
                                                     workspace: context.workspace, generation: generation)
            run.request = request.inspectionText
            set(run, for: stage)
            guard send else { return }
            guard let key = SceneCredentials.key(for: context.provider) else {
                run.error = "Add a key for \(context.provider.name) in Create → AI Provider."
                set(run, for: stage)
                return
            }
            activeStage = stage
            task = Task { await receive(request, key: key, stage: stage, generation: generation, context: context) }
        } catch {
            run.error = error.localizedDescription
            set(run, for: stage)
        }
    }

    private func receive(_ request: SceneRequest, key: String, stage: SceneStage, generation: SceneGeneration,
                         context: RequestContext) async {
        guard var current = run(for: stage) else { return }
        let started = Date.now
        var update: Task<Void, Never>?
        current.started = started
        current.state = "Waiting for response"
        set(current, for: stage)
        defer {
            update?.cancel()
            current.answer = redacted(current.answer, key: key)
            current.reasoning = redacted(current.reasoning, key: key)
            current.ended = .now
            set(current, for: stage)
            tokenTotals.record(current.usage)
            activeStage = nil
            task = nil
        }
        do {
            let source = try await SceneAPI().generate(request, key: key) { event in
                current.record(event, elapsed: Date.now.timeIntervalSince(started), key: key)
                guard update == nil else { return }
                update = Task { @MainActor in
                    do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                    self.set(current, for: stage)
                    update = nil
                }
            }
            try Task.checkCancellation()
            current.answer = redacted(source, key: key)
            switch generation {
            case .storyboard, .revision:
                let received = try SceneStoryboard.decode(current.answer, attachments: context.inputs.attachments)
                boardPreview = received.preview(attachments: context.inputs.attachments)
                board = received
                revision += 1
                current.state = "Ready for approval"
            case .animation(let approved, _):
                current.html = try FullScenePage.extractHTML(current.answer)
                if approved.requiresComplexMesh {
                    current.state = "Building 3D model"
                    set(current, for: stage)
                }
                scene = try await FullScenePage.prepare(current.html, inputs: context.inputs, storyboard: approved)
                current.state = "HTML received"
            }
        } catch {
            current.state = Task.isCancelled ? "Cancelled" : "Request failed"
            if !Task.isCancelled {
                let failure: any Error = if stage == .storyboard, let scene = error as? SceneError, case .response = scene {
                    SceneError.storyboardResponse
                } else { error }
                current.error = redacted(failure.localizedDescription, key: key)
                if error is FormaModeler.Failure, !current.html.isEmpty {
                    current.state = "3D build failed"
                    current.formaBuildFailed = true
                }
                current.offersBackup = context.provider == .nvidiaKimi && (error as? SceneError)?.offersNVIDIABackup == true
            }
            if stage == .animation, current.html.isEmpty {
                current.html = (try? FullScenePage.extractHTML(redacted(current.answer, key: key))) ?? ""
            }
        }
    }

    private func set(_ run: SceneRun, for stage: SceneStage) {
        switch stage {
        case .storyboard: storyboardRun = run
        case .animation: animationRun = run
        }
    }
}

struct SceneTokenTotals {
    private(set) var tokens = 0
    private(set) var requests = 0
    private(set) var reportedRequests = 0

    mutating func record(_ usage: SceneTokenUsage?) {
        requests += 1
        guard let total = usage?.total else { return }
        let sum = tokens.addingReportingOverflow(total)
        guard !sum.overflow else { return }
        tokens = sum.partialValue
        reportedRequests += 1
    }
}

struct SceneRun {
    let model: String
    var request = ""
    var started: Date?
    var ended: Date?
    var state = "Prepared request"
    var http: String?
    var firstResponse: TimeInterval?
    var firstReasoning: TimeInterval?
    var firstAnswer: TimeInterval?
    var finish: String?
    var streamDone = false
    var answer = ""
    var reasoning = ""
    var usage: SceneTokenUsage?
    var wire = ""
    var html = ""
    var error: String?
    var formaBuildFailed = false
    var buildRepair: SceneBuildRepair? {
        guard formaBuildFailed, let error, !html.isEmpty else { return nil }
        return SceneBuildRepair(previousHTML: html, diagnostic: error)
    }
    var offersBackup = false
    private var wireLimited = false

    mutating func record(_ event: SceneResponseEvent, elapsed: TimeInterval, key: String) {
        switch event {
        case .headers(let status, let contentType, let requestID):
            state = "Receiving response"
            http = ["HTTP \(status)", contentType, requestID.map { "Request ID \($0)" }]
                .compactMap { $0 }.map { redacted($0, key: key) }.joined(separator: " · ")
            firstResponse = elapsed
        case .wire(let text):
            guard !wireLimited else { return }
            let limit = 16 * 1024 * 1024 - wire.utf8.count
            let safe = redacted(text, key: key)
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
            answer += redacted(fragment, key: key)
        case .reasoning(let fragment):
            guard !fragment.isEmpty else { return }
            if firstReasoning == nil { firstReasoning = elapsed }
            if firstAnswer == nil { state = "Receiving reasoning" }
            reasoning += redacted(fragment, key: key)
        case .usage(let reported):
            if reported.hasCounts { usage = reported }
        case .finish(let reason):
            finish = redacted(reason, key: key)
        case .streamDone:
            streamDone = true
        }
    }

    static func time(_ seconds: TimeInterval) -> String {
        String(format: "%.1f s", max(0, seconds))
    }
}

private func redacted(_ text: String, key: String) -> String {
    key.isEmpty ? text : text.replacingOccurrences(of: key, with: "[redacted]")
}
