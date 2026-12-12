import Foundation
import Observation
import UIKit

struct SceneRun {
    enum State {
        case waiting, connected, planning, building, waitingForPreview, checking, ready, failed, cancelled
    }

    var state: State
    var error: String?
    var hyperMotionRepair: SceneRepair?
}

@MainActor
@Observable
final class SceneWorkflow {
    private struct RequestContext {
        let inputs: ProjectInputs
        let provider: SceneProvider
        let workspace: String
        let format: HyperMotionFormat
        var revision: HyperMotionRevision? = nil
    }

    private(set) var hyperMotionRun: SceneRun?
    private(set) var hyperMotionPage: HyperMotionPage?
    @ObservationIgnored private var context: RequestContext?
    @ObservationIgnored private var task: Task<Void, Never>?

    var canRetryHyperMotionRevision: Bool {
        guard let revision = context?.revision else { return false }
        return hyperMotionPage?.id == revision.basePageID
    }

    func hyperMotion(inputs: ProjectInputs, provider: SceneProvider, workspace: String, format: HyperMotionFormat) {
        guard task == nil else { return }
        context = RequestContext(inputs: inputs, provider: provider, workspace: workspace, format: format)
        sendHyperMotionRequest()
    }

    func restoreHyperMotion(_ page: HyperMotionPage) {
        guard task == nil else { return }
        hyperMotionPage = page
    }

    func waitForHyperMotion() async {
        await task?.value
    }

    func reviseHyperMotion(_ notes: String, displayedID: UUID) {
        guard task == nil, let page = hyperMotionPage, page.id == displayedID else { return }
        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !notes.isEmpty else { return }
        let inputs = ProjectInputs(brief: page.audioContext.brief, exactCopy: page.audioContext.exactCopy,
                                   attachments: page.attachments)
        let revision = HyperMotionRevision(basePageID: page.id, currentHTML: page.source, notes: notes)
        context = RequestContext(inputs: inputs, provider: page.audioContext.provider, workspace: page.audioContext.workspace,
                                 format: page.requestedFormat, revision: revision)
        sendHyperMotionRequest()
    }

    func sendHyperMotionRequest(repair: Bool = false) {
        guard task == nil, let context, context.revision == nil || canRetryHyperMotionRevision else { return }
        let fix = repair ? hyperMotionRun?.hyperMotionRepair : nil
        guard !repair || fix != nil else { return }
        guard !context.inputs.brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            hyperMotionRun = SceneRun(state: .failed, error: "Enter a creative brief to generate HyperMotion.")
            return
        }
        do {
            let request = try SceneAPI().makeRequest(context.inputs, provider: context.provider, workspace: context.workspace,
                                                     format: context.format, revision: context.revision, repair: fix)
            let key = try request.authorization()
            hyperMotionRun = SceneRun(state: .waiting)
            task = Task { await receive(request, key: key, context: context) }
        } catch {
            hyperMotionRun = SceneRun(state: .failed, error: error.localizedDescription)
        }
    }

    func cancel() { task?.cancel() }

    private func receive(_ request: SceneRequest, key: String?, context: RequestContext) async {
        let background = GenerationBackground(title: "Generating HyperMotion") { [weak self] in
            self?.cancel()
        }
        defer {
            background.finish(success: false)
            task = nil
        }

        var received = ""
        var html: String?
        do {
            let source = try await SceneAPI().generate(request, key: key) { [self] event in
                switch event {
                case .connected:
                    background.update(1, subtitle: "Connected to the AI provider")
                    hyperMotionRun?.state = .connected
                case .reasoning:
                    background.update(2, subtitle: "Receiving the AI response")
                    if hyperMotionRun?.state == .connected { hyperMotionRun?.state = .planning }
                case .content(let fragment):
                    guard !fragment.isEmpty else { return }
                    background.update(2, subtitle: "Receiving the AI response")
                    received += fragment
                    if hyperMotionRun?.state != .building { hyperMotionRun?.state = .building }
                }
            }
            try Task.checkCancellation()
            background.finish(success: true)
            let document = try FullScenePage.extractHTML(redacted(source, key: key))
            html = document
            if UIApplication.shared.applicationState == .background {
                hyperMotionRun?.state = .waitingForPreview
                try await GenerationBackground.waitForForeground()
            }
            hyperMotionRun?.state = .checking
            let page = HyperMotionPage(source: document, requestedFormat: context.format, revisionOf: context.revision?.basePageID,
                                       attachments: context.inputs.attachments,
                                       audioContext: .init(provider: context.provider, workspace: context.workspace,
                                                           brief: context.inputs.brief, exactCopy: context.inputs.exactCopy))
            try await HyperMotionWebView.validate(page)
            try Task.checkCancellation()
            hyperMotionPage = page
            hyperMotionRun = SceneRun(state: .ready)
        } catch {
            if Task.isCancelled && !background.expired {
                hyperMotionRun = SceneRun(state: .cancelled)
                return
            }
            let message = background.expired ? "iOS ended this background request. You can try again from this step."
                : redacted(error.localizedDescription, key: key)
            let canRepair = background.expired || html != nil || error is FullScenePage.ExtractionError
                || isRepairable(error)
            let previous = html ?? redacted(received, key: key)
            let repair = canRepair ? SceneRepair(previousSource: previous.isEmpty ? nil : previous, diagnostic: message) : nil
            hyperMotionRun = SceneRun(state: .failed, error: message, hyperMotionRepair: repair)
        }
    }

    private func isRepairable(_ error: any Error) -> Bool {
        switch error as? SceneError {
        case .incomplete, .response, .timeout, .interrupted: true
        default: false
        }
    }

    private func redacted(_ text: String, key: String?) -> String {
        guard let key, !key.isEmpty else { return text }
        return text.replacingOccurrences(of: key, with: "[redacted]")
    }
}
