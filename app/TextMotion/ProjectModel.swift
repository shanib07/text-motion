import Foundation
import Observation

@MainActor
@Observable
final class ProjectModel {
    enum Screen { case create, storyboard, preview }

    private enum Action: Codable {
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

    private struct Pending: Codable {
        let action: Action
        private(set) var key = UUID()
        var receipt: JobReceipt?
    }

    private struct SavedOperation: Codable {
        let scope: String
        let operation: Pending
    }

    var brief = ""
    var exactCopy = ""
    let images = ProjectImages()
    var message: String?
    private(set) var screen: Screen = .create
    private(set) var storyboard: HTMLArtifact?
    private(set) var animation: HTMLArtifact?
    private(set) var video: URL?
    private(set) var progress: String?
    private(set) var revisionNumber = 0
    private(set) var generatesVideoDirectly = false
    private(set) var sceneProvider = SceneProvider(rawValue: UserDefaults.standard.string(forKey: "TextMotionSceneProvider") ?? "") ?? .nvidiaKimi
    private(set) var sceneWorkspace = UserDefaults.standard.string(forKey: "TextMotionSceneWorkspace") ?? ""
    private var project: ProjectSnapshot?
    private var displayedStoryboard: String?
    private var pending: Pending?
    private let client = ServiceClient()
    @ObservationIgnored private var checkedSavedOperation = false

    var isBusy: Bool { progress != nil }
    var canRetry: Bool { pending != nil && !isBusy }
    var isSample: Bool { project?.mode == "mock" }
    var isDirectVideo: Bool { project?.mode == "qwen" }
    var motionDirection: MotionDirection? { project?.motionDirection }
    var motionReview: MotionReview? { project?.motionReview }
    var usesLocalMotion: Bool { project?.motionSource == "local" }
    var usesSceneAPI: Bool { sceneProvider != .pairedMac }
    var canCreate: Bool { !brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isBusy && !images.isImporting }
    var canApprove: Bool { displayedStoryboard != nil && displayedStoryboard == storyboard?.id && !isBusy }

    func loadServiceMode() async {
        #if DEBUG && !targetEnvironment(simulator)
        do {
            if try SceneCredentials.importStagedNVIDIAKey() {
                sceneProvider = .nvidiaKimi
                UserDefaults.standard.set(sceneProvider.rawValue, forKey: "TextMotionSceneProvider")
                message = nil
            }
        } catch {
            message = "Text Motion could not import the NVIDIA key from this iPhone’s private storage."
        }
        #endif
        guard !usesSceneAPI else { return }
        if let directVideo = try? await client.generatesVideoDirectly() {
            generatesVideoDirectly = directVideo
        }
    }

    func create() {
        guard canCreate, !usesSceneAPI else { return }
        let inputs = ProjectInputs(brief: brief, exactCopy: exactCopy.isEmpty ? nil : exactCopy, attachments: images.attachments)
        start(Pending(action: .create(inputs)))
    }

    func saveSceneProvider(_ provider: SceneProvider, workspace: String, key: String) throws {
        let workspace = workspace.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if provider == .qwen && !SceneAPI.isWorkspace(workspace) { throw SceneError.invalidWorkspace }
        if provider != .pairedMac {
            let newKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !newKey.isEmpty { try SceneCredentials.save(newKey, for: provider) }
            else if SceneCredentials.key(for: provider) == nil { throw SceneError.invalidKey }
        }
        sceneProvider = provider
        UserDefaults.standard.set(provider.rawValue, forKey: "TextMotionSceneProvider")
        if provider == .qwen {
            sceneWorkspace = workspace
            UserDefaults.standard.set(workspace, forKey: "TextMotionSceneWorkspace")
        }
        message = nil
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

    func reconnectPairedJob() {
        guard !usesSceneAPI, !isBusy else { return }
        if let pending {
            start(pending)
            return
        }
        guard !checkedSavedOperation else { return }
        checkedSavedOperation = true
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["TEXT_MOTION_RESET_PAIRED_JOB"] == "1" {
            clearSavedOperation()
            return
        }
        #endif
        guard let file = try? recoveryFile(), let data = try? Data(contentsOf: file),
              let saved = try? JSONDecoder().decode(SavedOperation.self, from: data),
              saved.scope == client.recoveryScope else { return }
        if case let .create(inputs) = saved.operation.action {
            brief = inputs.brief
            exactCopy = inputs.exactCopy ?? ""
            images.restoreAttachments(inputs.attachments)
        }
        start(saved.operation)
    }

    func storyboardDisplayed(_ id: String?) {
        displayedStoryboard = id == storyboard?.id ? id : nil
    }

    func showCreate() {
        guard !isBusy else { return }
        clearSavedOperation()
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
                    animation = try await client.artifact(.animation, path: path, hash: hash,
                        duration: current.motionDirection.map { Double($0.durationSeconds) } ?? 10)
                    video = nil
                }
            } catch {
                message = description(for: error)
            }
        }
    }

    private func start(_ operation: Pending) {
        guard !isBusy else { return }
        checkedSavedOperation = true
        message = nil
        pending = operation
        if case .create = operation.action, generatesVideoDirectly {
            progress = "Writing animation code…"
        } else {
            progress = operation.action.progress
        }
        Task { await run() }
    }

    private func run() async {
        defer { progress = nil }
        var reconnects = 0
        while let operation = pending {
            do {
                try await GenerationBackground.waitForForeground()
                try await run(operation)
                reconnects = 0
            } catch let error as URLError where Self.canReconnect(error) && reconnects < 3 {
                reconnects += 1
                progress = "Reconnecting to the Mac…"
                try? await Task.sleep(for: .seconds(reconnects * 2))
            } catch {
                if error is ServiceProblem || error is ClientError {
                    pending = nil
                    clearSavedOperation()
                }
                message = description(for: error)
                return
            }
        }
    }

    private func run(_ operation: Pending) async throws {
        var operation = operation
        try save(operation)
        let receipt: JobReceipt
        if let recorded = operation.receipt {
            receipt = recorded
        } else {
            receipt = try await submit(operation)
        }
        try verify(receipt, for: operation.action)
        if operation.receipt == nil {
            operation.receipt = receipt
            pending = operation
            try save(operation)
        }
        if project?.projectId != receipt.projectId {
            try await restorePreviewWhileWaiting(for: operation.action, receipt: receipt)
        }
        try await waitForJob(receipt)

        let current = try await client.project(receipt.projectId)
        try verify(current, for: receipt)
        switch operation.action {
        case .create:
            if current.mode == "qwen", let build = receipt.buildId {
                storyboard = nil
                displayedStoryboard = nil
                animation = nil
                video = nil
                project = current
                screen = .preview
                finishExport(project: current.projectId, revision: receipt.revisionId, build: build)
                return
            }
            guard receipt.buildId == nil else { throw ClientError.changedProject }
            try await loadStoryboard(current, newProject: true)
        case .revise:
            try await loadStoryboard(current, newProject: false)
        case .build:
            progress = "Loading validated animation…"
            try await loadAnimationPreview(current)
            if current.motionDirection != nil, let build = current.currentBuildId {
                finishExport(project: current.projectId, revision: receipt.revisionId, build: build)
                return
            }
        case .export:
            guard let build = receipt.buildId else { throw ClientError.invalidResponse }
            progress = "Downloading MP4…"
            video = try await client.downloadVideo(path: current.links.mp4, build: build)
            project = current
        }
        pending = nil
    }

    private func finishExport(project: String, revision: String, build: String) {
        let export = Pending(action: .export(project: project, revision: revision, build: build))
        pending = export
        progress = export.action.progress
    }

    private func verify(_ project: ProjectSnapshot, for receipt: JobReceipt) throws {
        guard project.projectId == receipt.projectId, project.currentRevisionId == receipt.revisionId,
              receipt.buildId == nil || project.currentBuildId == receipt.buildId else {
            throw ClientError.changedProject
        }
    }

    private func restorePreviewWhileWaiting(for action: Action, receipt: JobReceipt) async throws {
        switch action {
        case .create:
            break
        case .revise(_, let base, _):
            let current = try await client.project(receipt.projectId)
            guard current.projectId == receipt.projectId,
                  current.currentRevisionId == base || current.currentRevisionId == receipt.revisionId else {
                throw ClientError.changedProject
            }
            try await loadStoryboard(current, newProject: true)
        case .build:
            let current = try await client.project(receipt.projectId)
            guard current.projectId == receipt.projectId, current.currentRevisionId == receipt.revisionId else {
                throw ClientError.changedProject
            }
            try await loadStoryboard(current, newProject: true)
        case .export:
            let current = try await client.project(receipt.projectId)
            try verify(current, for: receipt)
            if current.links.storyboard != nil { try await loadStoryboard(current, newProject: true) }
            try await loadAnimationPreview(current)
        }
    }

    private func loadAnimationPreview(_ current: ProjectSnapshot) async throws {
        if current.mode != "qwen" {
            animation = try await client.artifact(.animation, path: current.links.animation, hash: current.animationSha256,
                duration: current.motionDirection.map { Double($0.durationSeconds) } ?? 10)
        }
        project = current
        video = nil
        screen = .preview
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
            return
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
        while true {
            try await GenerationBackground.waitForForeground()
            let result = try await client.progress(receipt)
            guard result.receipt.matches(receipt) else { throw ClientError.changedProject }
            switch result.status {
            case .succeeded: return
            case .failed: throw result.error ?? ServiceProblem(message: "The local operation failed.", retryable: true)
            case .queued, .running:
                switch result.phase {
                case "choosing_motion": progress = "Choosing a motion style…"
                case "rendering_storyboard_stills": progress = "Drawing storyboard frames…"
                case "reviewing_frames": progress = "Reviewing rendered frames…"
                case "generating_animation": progress = "Choreographing the approved shots…"
                case "validating_animation": progress = "Checking the animation frame by frame…"
                case "building_local_motion": progress = "Rendering the approved motion…"
                case "repairing_animation": progress = "Refining the motion…"
                case "writing_scene": progress = "Writing animation code…"
                case "repairing_scene": progress = "Fixing the scene before rendering…"
                case "rendering_mp4": progress = "Rendering MP4 on the Mac…"
                default: break
                }
                try await Task.sleep(for: .milliseconds(450))
            }
        }
    }

    private static func canReconnect(_ error: URLError) -> Bool {
        switch error.code {
        case .networkConnectionLost, .notConnectedToInternet, .timedOut, .cannotConnectToHost,
             .cannotFindHost, .dnsLookupFailed, .dataNotAllowed: true
        default: false
        }
    }

    private func recoveryFile() throws -> URL {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        return root.appending(path: "Paired Motion", directoryHint: .isDirectory)
            .appending(path: "latest-job.json", directoryHint: .notDirectory)
    }

    private func save(_ operation: Pending) throws {
        guard let scope = client.recoveryScope else { throw ClientError.missingMac }
        let file = try recoveryFile()
        var directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        let data = try JSONEncoder().encode(SavedOperation(scope: scope, operation: operation))
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func clearSavedOperation() {
        if let file = try? recoveryFile() { try? FileManager.default.removeItem(at: file) }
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
        return "Could not reach the local service. Check that the Mac service is running and reachable, then retry."
    }
}
