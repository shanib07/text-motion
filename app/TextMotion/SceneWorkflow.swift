import Foundation
import Observation
import UIKit

enum SceneStage: String, CaseIterable {
    case storyboard = "Storyboard"
    case animation = "Animation"
    case hyperMotion = "HyperMotion"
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

    private struct HyperMotionDraft {
        let context: RequestContext
        let format: HyperMotionFormat
        var revision: HyperMotionRevision?
    }

    private(set) var storyboardRun: SceneRun?
    private(set) var animationRun: SceneRun?
    private(set) var hyperMotionRun: SceneRun?
    private(set) var boardPreview: HTMLArtifact?
    private(set) var scene: FullScenePage.PreparedScene?
    private(set) var hyperMotionPage: HyperMotionPage?
    private(set) var revision = 0
    private(set) var activeStage: SceneStage?
    private var tokenTotals = SceneTokenTotals()
    private var hyperMotionTokenTotals = SceneTokenTotals()
    private(set) var draftRequests: [SceneStage: String] = [:]
    @ObservationIgnored private var context: RequestContext?
    @ObservationIgnored private var hyperMotionDraft: HyperMotionDraft?
    @ObservationIgnored private var board: SceneStoryboard?
    @ObservationIgnored private var storyboardGeneration = SceneGeneration.storyboard
    @ObservationIgnored private var systemPrompts: [SceneStage: String] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?

    var isBusy: Bool { activeStage != nil }
    var hyperMotionRequestFormat: HyperMotionFormat? { hyperMotionDraft?.format }
    var isHyperMotionRevision: Bool { hyperMotionDraft?.revision != nil }
    var canRetryHyperMotionRevision: Bool {
        guard let revision = hyperMotionDraft?.revision else { return false }
        return hyperMotionPage?.id == revision.basePageID
    }

    var storyboardSoundEvents: [SceneSound.Event] {
        board?.shots.map { SceneSound.Event(t: $0.start, name: "shot", sound: nil) } ?? []
    }

    func run(for stage: SceneStage) -> SceneRun? {
        switch stage {
        case .storyboard: storyboardRun
        case .animation: animationRun
        case .hyperMotion: hyperMotionRun
        }
    }

    func tokenTotals(for stage: SceneStage) -> SceneTokenTotals {
        stage == .hyperMotion ? hyperMotionTokenTotals : tokenTotals
    }

    func hyperMotion(inputs: ProjectInputs, provider: SceneProvider, workspace: String, format: HyperMotionFormat, send: Bool) {
        guard !isBusy, provider.supportsHyperMotion else { return }
        let context = RequestContext(inputs: inputs, provider: provider, workspace: workspace)
        hyperMotionDraft = HyperMotionDraft(context: context, format: format)
        hyperMotionTokenTotals = SceneTokenTotals()
        perform(.hyperMotion, generation: .hyperMotion(format: format), context: context, send: send)
    }

    func reviseHyperMotion(_ notes: String, displayedID: UUID) {
        guard !isBusy, let page = hyperMotionPage, page.id == displayedID else { return }
        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !notes.isEmpty else { return }
        let inputs = ProjectInputs(brief: page.audioContext.brief, exactCopy: page.audioContext.exactCopy,
                                   attachments: page.attachments)
        let context = RequestContext(inputs: inputs, provider: page.audioContext.provider, workspace: page.audioContext.workspace)
        let revision = HyperMotionRevision(basePageID: page.id, currentHTML: page.source, notes: notes)
        hyperMotionDraft = HyperMotionDraft(context: context, format: page.requestedFormat, revision: revision)
        sendHyperMotionRequest()
    }

    func sendHyperMotionRequest(repair: Bool = false) {
        guard !isBusy, let draft = hyperMotionDraft, draft.revision == nil || canRetryHyperMotionRevision else { return }
        let fix = repair ? hyperMotionRun?.hyperMotionRepair : nil
        guard !repair || fix != nil else { return }
        perform(.hyperMotion, generation: .hyperMotion(format: draft.format, revision: draft.revision, repair: fix),
                context: draft.context)
    }

    func editPrompt(for stage: SceneStage) throws -> (prompt: String, bundled: String)? {
        guard !isBusy, let context, let generation = requestGeneration(for: stage) else { return nil }
        let bundled = try FullScenePage.instructions(for: generation,
                                                    hasTransparentAssets: context.inputs.attachments.contains(where: \.hasTransparency))
        let prompt = systemPrompts[stage] ?? bundled
        if run(for: stage)?.request.isEmpty ?? true, draftRequests[stage] == nil {
            draftRequests[stage] = try makeRequest(generation: generation, context: context, systemPrompt: prompt,
                                                   storyboardRepair: stage == .storyboard ? storyboardRun?.storyboardRepair : nil).inspectionText
        }
        return (prompt, bundled)
    }

    func savePrompt(_ override: String?, for stage: SceneStage) throws {
        guard !isBusy, let context, let generation = requestGeneration(for: stage) else { return }
        let draft = try makeRequest(generation: generation, context: context, systemPrompt: override,
                                    storyboardRepair: stage == .storyboard ? storyboardRun?.storyboardRepair : nil)
        systemPrompts[stage] = override
        draftRequests[stage] = draft.inspectionText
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

    func sendStoryboardRequest(useBackup: Bool = false) {
        guard !isBusy, let context else { return }
        guard !useBackup || storyboardRun?.offersBackup == true else { return }
        let selected = useBackup ? context.nvidiaBackup : context
        self.context = selected
        perform(.storyboard, generation: storyboardGeneration, context: selected,
                storyboardRepair: storyboardRun?.storyboardRepair)
    }

    func revise(_ notes: String, displayedID: String) {
        guard !isBusy, boardPreview?.id == displayedID, let board, let context else { return }
        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !notes.isEmpty else { return }
        storyboardGeneration = .revision(board, notes: notes)
        perform(.storyboard, generation: storyboardGeneration, context: context)
    }

    func approve(displayedID: String, useBackup: Bool = false) {
        guard !isBusy, boardPreview?.id == displayedID, let board, let context else { return }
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
        draftRequests[.animation] = nil
    }

    private func requestGeneration(for stage: SceneStage) -> SceneGeneration? {
        switch stage {
        case .storyboard: return storyboardGeneration
        case .animation: return board.map { .animation(approved: $0, repair: animationRun?.buildRepair) }
        case .hyperMotion: return nil
        }
    }

    private func makeRequest(generation: SceneGeneration, context: RequestContext,
                             systemPrompt: String?, storyboardRepair: SceneRepair? = nil) throws -> SceneRequest {
        try SceneAPI().makeRequest(context.inputs, provider: context.provider, workspace: context.workspace,
                                   generation: generation, storyboardRepair: storyboardRepair,
                                   systemPrompt: systemPrompt)
    }

    private func perform(_ stage: SceneStage, generation: SceneGeneration, context: RequestContext, send: Bool = true,
                         storyboardRepair: SceneRepair? = nil) {
        var run = SceneRun(model: context.provider.name)
        draftRequests[stage] = nil
        do {
            guard !context.inputs.brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                run.error = stage == .hyperMotion ? "Enter a creative brief to generate HyperMotion."
                                                  : "Enter a creative brief to create a storyboard."
                set(run, for: stage)
                return
            }
            let request = try makeRequest(generation: generation, context: context,
                                          systemPrompt: systemPrompts[stage], storyboardRepair: storyboardRepair)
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
        let background = GenerationBackground(title: "Generating \(stage.rawValue)") { [weak self] in
            self?.cancel()
        }
        let started = Date.now
        var update: Task<Void, Never>?
        current.started = started
        current.state = "Waiting for response"
        set(current, for: stage)
        defer {
            background.finish(success: false)
            update?.cancel()
            current.answer = redacted(current.answer, key: key)
            current.reasoning = redacted(current.reasoning, key: key)
            current.ended = .now
            set(current, for: stage)
            if stage == .hyperMotion { hyperMotionTokenTotals.record(current.usage) }
            else { tokenTotals.record(current.usage) }
            activeStage = nil
            task = nil
        }
        do {
            let source = try await SceneAPI().generate(request, key: key) { event in
                current.record(event, elapsed: Date.now.timeIntervalSince(started), key: key)
                switch event {
                case .headers: background.update(1, subtitle: "Connected to the AI provider")
                case .reasoning, .answer: background.update(2, subtitle: "Receiving the AI response")
                default: break
                }
                guard update == nil else { return }
                update = Task { @MainActor in
                    do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                    self.set(current, for: stage)
                    update = nil
                }
            }
            try Task.checkCancellation()
            current.answer = redacted(source, key: key)
            background.finish(success: true)
            switch generation {
            case .storyboard, .revision:
                let received = try SceneStoryboard.decode(current.answer, inputs: context.inputs)
                animationRun = nil
                scene = nil
                draftRequests[.animation] = nil
                boardPreview = received.preview(attachments: context.inputs.attachments)
                board = received
                revision += 1
                current.state = "Ready for approval"
            case .animation(let approved, _):
                current.html = try FullScenePage.extractHTML(current.answer)
                try await waitToCheckPreview(stage, current: &current)
                if approved.requiresComplexMesh {
                    current.state = "Building 3D model"
                    set(current, for: stage)
                }
                let artifact = try await FullScenePage.prepare(current.html, inputs: context.inputs, storyboard: approved)
                current.state = "Checking animation"
                set(current, for: stage)
                try await ArtifactWebView.validateScene(artifact, storyboard: approved)
                try Task.checkCancellation()
                scene = try FullScenePage.save(artifact)
                current.state = "Ready to preview"
            case .hyperMotion(let format, let revision, _):
                current.html = try FullScenePage.extractHTML(current.answer)
                try await waitToCheckPreview(stage, current: &current)
                current.state = "Checking HyperFrames playback"
                set(current, for: stage)
                let page = HyperMotionPage(source: current.html, requestedFormat: format, revisionOf: revision?.basePageID,
                    attachments: context.inputs.attachments,
                    audioContext: .init(provider: context.provider, workspace: context.workspace,
                                        brief: context.inputs.brief, exactCopy: context.inputs.exactCopy))
                try await HyperMotionWebView.validate(page)
                try Task.checkCancellation()
                hyperMotionPage = page
                current.state = "Ready to preview"
            }
        } catch {
            current.state = Task.isCancelled ? "Cancelled" : "Request failed"
            if background.expired {
                current.state = "Request interrupted"
                current.error = "iOS ended this background request. You can try again from this step."
                current.repairableOutput = true
            } else if !Task.isCancelled {
                let failure: any Error = if stage == .storyboard, let scene = error as? SceneError, case .response = scene {
                    SceneError.storyboardResponse
                } else { error }
                current.error = redacted(failure.localizedDescription, key: key)
                if error is FormaModeler.Failure {
                    current.state = "3D build failed"
                    current.repairableOutput = true
                } else if error is ArtifactWebView.SceneValidationError {
                    current.state = "Animation check failed"
                    current.repairableOutput = true
                } else if stage == .hyperMotion, !current.html.isEmpty {
                    current.state = "HyperFrames check failed"
                    current.repairableOutput = true
                } else if error is FullScenePage.ExtractionError || error is SceneStoryboard.ValidationError {
                    current.repairableOutput = true
                } else if let sceneError = error as? SceneError {
                    switch sceneError {
                    case .incomplete, .response, .timeout, .interrupted: current.repairableOutput = true
                    default: break
                    }
                }
                current.offersBackup = context.provider == .nvidiaKimi && (error as? SceneError)?.offersNVIDIABackup == true
            }
            if stage == .animation, current.html.isEmpty {
                current.html = (try? FullScenePage.extractHTML(redacted(current.answer, key: key))) ?? ""
            }
        }
    }

    private func waitToCheckPreview(_ stage: SceneStage, current: inout SceneRun) async throws {
        guard UIApplication.shared.applicationState == .background else { return }
        current.state = "Response received. Open Text Motion to check the preview."
        set(current, for: stage)
        try await GenerationBackground.waitForForeground()
    }

    private func set(_ run: SceneRun, for stage: SceneStage) {
        switch stage {
        case .storyboard: storyboardRun = run
        case .animation: animationRun = run
        case .hyperMotion: hyperMotionRun = run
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
    var repairableOutput = false
    var buildRepair: SceneRepair? {
        guard repairableOutput, let error else { return nil }
        let previous = !html.isEmpty && html.utf8.count <= 80 * 1024 ? html : nil
        return SceneRepair(previousSource: previous, diagnostic: error)
    }
    var storyboardRepair: SceneRepair? {
        guard repairableOutput, let error else { return nil }
        let previous = !answer.isEmpty && answer.utf8.count <= 48 * 1024 ? answer : nil
        return SceneRepair(previousSource: previous, diagnostic: error)
    }
    var hyperMotionRepair: SceneRepair? {
        guard repairableOutput, let error else { return nil }
        let previous = html.isEmpty ? answer : html
        return SceneRepair(previousSource: previous.isEmpty ? nil : previous, diagnostic: error)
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
