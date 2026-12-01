import Foundation
import Observation

@MainActor
@Observable
final class ProjectModel {
    enum Screen { case create, storyboard, preview }

    private enum Action {
        case create(ProjectInputs)
        case revise(project: String, revision: String, notes: String)
        case build(project: String, revision: String, hash: String)
        case export(project: String, revision: String, build: String)

        var progress: String {
            switch self {
            case .create: "Creating storyboard…"
            case .revise: "Revising storyboard…"
            case .build: "Building and checking animation…"
            case .export: "Rendering MP4 on the Mac…"
            }
        }
    }

    private struct Pending {
        let action: Action
        let key = UUID()
        var receipt: JobReceipt?
    }

    var brief = ""
    var exactCopy = ""
    var message: String?
    private(set) var screen: Screen = .create
    private(set) var storyboard: HTMLArtifact?
    private(set) var animation: HTMLArtifact?
    private(set) var video: URL?
    private(set) var progress: String?
    private(set) var revisionNumber = 0
    private var project: ProjectSnapshot?
    private var displayedStoryboard: String?
    private var pending: Pending?
    private let client = ServiceClient()

    var isBusy: Bool { progress != nil }
    var canRetry: Bool { pending != nil && !isBusy }
    var isSample: Bool { project?.mode == "mock" }
    var usesLocalMotion: Bool { project?.motionSource == "local" }
    var canCreate: Bool { !brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isBusy }
    var canApprove: Bool { displayedStoryboard != nil && displayedStoryboard == storyboard?.id && !isBusy }

    func create() {
        guard canCreate else { return }
        start(Pending(action: .create(ProjectInputs(brief: brief, exactCopy: exactCopy.isEmpty ? nil : exactCopy))))
    }

    func revise(notes: String) {
        guard !isBusy, let project, let revision = project.currentRevisionId else { return }
        start(Pending(action: .revise(project: project.projectId, revision: revision, notes: notes)))
    }

    func approve() {
        guard canApprove, let project, let revision = project.currentRevisionId, let storyboard else { return }
        start(Pending(action: .build(project: project.projectId, revision: revision, hash: storyboard.sha256)))
    }

    func export() {
        guard !isBusy, let project, let revision = project.currentRevisionId, let build = project.currentBuildId else { return }
        start(Pending(action: .export(project: project.projectId, revision: revision, build: build)))
    }

    func retry() {
        guard let pending else { return }
        start(pending)
    }

    func storyboardDisplayed(_ id: String?) {
        displayedStoryboard = id == storyboard?.id ? id : nil
    }

    func showCreate() {
        guard !isBusy else { return }
        pending = nil
        message = nil
        screen = .create
    }

    func showStoryboard() {
        guard !isBusy else { return }
        pending = nil
        message = nil
        displayedStoryboard = nil
        screen = .storyboard
    }

    func showPreview() {
        guard animation != nil, !isBusy else { return }
        message = nil
        screen = .preview
    }

    func refreshStoryboard() {
        guard !isBusy, let id = project?.projectId else { return }
        message = nil
        pending = nil
        progress = "Loading current storyboard…"
        Task {
            defer { progress = nil }
            do {
                let current = try await client.project(id)
                try await loadStoryboard(current, newProject: false)
                if let path = current.links.animation, let hash = current.animationSha256,
                   animation?.sha256 != hash {
                    animation = try await client.artifact(.animation, path: path, hash: hash)
                    video = nil
                }
            } catch {
                message = description(for: error)
            }
        }
    }

    private func start(_ operation: Pending) {
        guard !isBusy else { return }
        message = nil
        pending = operation
        progress = operation.action.progress
        Task { await run(operation) }
    }

    private func run(_ operation: Pending) async {
        defer { progress = nil }
        do {
            let receipt: JobReceipt
            if let recorded = operation.receipt {
                receipt = recorded
            } else {
                receipt = try await submit(operation)
            }
            try verify(receipt, for: operation.action)
            pending?.receipt = receipt
            try await waitForJob(receipt)

            let current = try await client.project(receipt.projectId)
            guard current.projectId == receipt.projectId, current.currentRevisionId == receipt.revisionId,
                  receipt.buildId == nil || current.currentBuildId == receipt.buildId else {
                throw ClientError.changedProject
            }
            switch operation.action {
            case .create:
                try await loadStoryboard(current, newProject: true)
            case .revise:
                try await loadStoryboard(current, newProject: false)
            case .build:
                progress = "Loading validated animation…"
                animation = try await client.artifact(.animation, path: current.links.animation, hash: current.animationSha256)
                project = current
                video = nil
                screen = .preview
            case .export:
                guard let build = receipt.buildId else { throw ClientError.invalidResponse }
                progress = "Downloading MP4…"
                video = try await client.downloadVideo(path: current.links.mp4, build: build)
                project = current
            }
            pending = nil
        } catch {
            if error is ServiceProblem || error is ClientError { pending = nil }
            message = description(for: error)
        }
    }

    private func submit(_ operation: Pending) async throws -> JobReceipt {
        switch operation.action {
        case .create(let inputs):
            try await client.create(inputs, key: operation.key)
        case let .revise(project, revision, notes):
            try await client.revise(project: project, revision: revision, notes: notes, key: operation.key)
        case let .build(project, revision, hash):
            try await client.build(project: project, revision: revision, hash: hash, key: operation.key)
        case let .export(project, revision, build):
            try await client.export(project: project, revision: revision, build: build, key: operation.key)
        }
    }

    private func verify(_ receipt: JobReceipt, for action: Action) throws {
        let matches: Bool
        switch action {
        case .create:
            matches = receipt.buildId == nil
        case let .revise(project, baseRevision, _):
            matches = receipt.projectId == project && receipt.revisionId != baseRevision && receipt.buildId == nil
        case let .build(project, revision, _):
            matches = receipt.projectId == project && receipt.revisionId == revision && receipt.buildId != nil
        case let .export(project, revision, build):
            matches = receipt.projectId == project && receipt.revisionId == revision && receipt.buildId == build
        }
        if !matches { throw ClientError.changedProject }
    }

    private func waitForJob(_ receipt: JobReceipt) async throws {
        let deadline = ContinuousClock.now + .seconds(360)
        while ContinuousClock.now < deadline {
            let result = try await client.progress(receipt)
            guard result.receipt.matches(receipt) else { throw ClientError.changedProject }
            switch result.status {
            case .succeeded: return
            case .failed: throw result.error ?? ServiceProblem(message: "The local operation failed.", retryable: true)
            case .queued, .running: try await Task.sleep(for: .milliseconds(450))
            }
        }
        throw URLError(.timedOut)
    }

    private func loadStoryboard(_ current: ProjectSnapshot, newProject: Bool) async throws {
        let board = try await client.artifact(.storyboard, path: current.links.storyboard, hash: current.storyboardSha256)
        if newProject { revisionNumber = 1 }
        else if storyboard?.id != board.id { revisionNumber += 1 }
        if storyboard?.id != board.id {
            displayedStoryboard = nil
            video = nil
            animation = nil
        }
        storyboard = board
        project = current
        screen = .storyboard
    }

    private func description(for error: any Error) -> String {
        guard let error = error as? URLError else { return error.localizedDescription }
        if error.code == .timedOut { return "The local service is taking longer than expected. Tap Retry to check again." }
        return "Could not reach the mock service. Start it on your Mac at 127.0.0.1:8787, then retry."
    }
}
