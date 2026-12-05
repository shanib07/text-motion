import Foundation
import ImageIO
import UniformTypeIdentifiers
import Observation

@MainActor
@Observable
final class ProjectModel {
    enum Screen { case create, storyboard, preview, scene }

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
    private(set) var attachments: [ProjectAttachment] = []
    private(set) var importingImages = false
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
    private(set) var sceneArtifact: HTMLArtifact?
    private(set) var sceneFile: URL?
    private(set) var offersNVIDIABackup = false
    private var project: ProjectSnapshot?
    private var displayedStoryboard: String?
    private var pending: Pending?
    private let client = ServiceClient()

    var isBusy: Bool { progress != nil }
    var canRetry: Bool { pending != nil && !isBusy }
    var isSample: Bool { project?.mode == "mock" }
    var isDirectVideo: Bool { project?.mode == "qwen" }
    var motionDirection: MotionDirection? { project?.motionDirection }
    var motionReview: MotionReview? { project?.motionReview }
    var usesLocalMotion: Bool { project?.motionSource == "local" }
    var usesSceneAPI: Bool { sceneProvider != .pairedMac }
    var canCreate: Bool { !brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isBusy && !importingImages }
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
        guard canCreate else { return }
        let inputs = ProjectInputs(brief: brief, exactCopy: exactCopy.isEmpty ? nil : exactCopy, attachments: attachments)
        if usesSceneAPI {
            generateScene(inputs)
        } else {
            start(Pending(action: .create(inputs)))
        }
    }

    func generateWithNVIDIABackup() {
        guard offersNVIDIABackup, canCreate else { return }
        do {
            try saveSceneProvider(.nvidiaStep, workspace: "", key: "")
            create()
        } catch {
            message = error.localizedDescription
        }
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
        offersNVIDIABackup = false
        UserDefaults.standard.set(provider.rawValue, forKey: "TextMotionSceneProvider")
        if provider == .qwen {
            sceneWorkspace = workspace
            UserDefaults.standard.set(workspace, forKey: "TextMotionSceneWorkspace")
        }
        message = nil
    }

    private func generateScene(_ inputs: ProjectInputs) {
        let provider = sceneProvider
        let workspace = sceneWorkspace
        guard let key = SceneCredentials.key(for: provider) else {
            message = "Add your model API key in AI Provider settings."
            return
        }
        pending = nil
        offersNVIDIABackup = false
        message = nil
        progress = "Writing animation with \(provider.name)…"
        Task {
            defer { progress = nil }
            do {
                let source = try await SceneAPI().generate(inputs, provider: provider, workspace: workspace, key: key)
                progress = "Preparing the HTML scene…"
                let scene = try FullScenePage.prepare(source, inputs: inputs)
                sceneArtifact = scene.artifact
                sceneFile = scene.file
                screen = .scene
            } catch let error as SceneError where provider == .nvidiaKimi && error.offersNVIDIABackup {
                offersNVIDIABackup = true
                message = "NVIDIA’s Kimi endpoint didn’t complete the request. You can try the same brief with Step 5 using your saved key."
            } catch {
                message = error.localizedDescription
            }
        }
    }

    func removeAttachment(_ id: UUID) {
        attachments.removeAll { $0.id == id }
    }

    func importAttachments(_ result: Result<[URL], any Error>) {
        guard !importingImages else { return }
        importingImages = true
        message = nil
        let remaining = 4 - attachments.count
        Task {
            defer { importingImages = false }
            do {
                let urls = try result.get()
                let imported = await Task.detached {
                    urls.prefix(remaining).compactMap { Self.readAttachment($0) }
                }.value
                attachments.append(contentsOf: imported)
                if urls.count > remaining { message = "You can attach up to four images." }
                else if imported.count != urls.count { message = "Some images could not be imported. Try a smaller JPG or PNG." }
            } catch {
                message = "Could not open the selected images."
            }
        }
    }

    nonisolated private static func readAttachment(_ url: URL) -> ProjectAttachment? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        for size in [1536, 1024, 768] {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: size
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(destination, image, nil)
            if CGImageDestinationFinalize(destination), data.length <= 2 * 1024 * 1024 {
                return ProjectAttachment(name: String(url.lastPathComponent.prefix(150)), data: data as Data)
            }
        }
        return nil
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
        message = nil
        pending = operation
        if case .create = operation.action, generatesVideoDirectly {
            progress = "Writing animation code…"
        } else {
            progress = operation.action.progress
        }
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
                if current.mode == "qwen", let build = receipt.buildId {
                    storyboard = nil
                    displayedStoryboard = nil
                    animation = nil
                    video = nil
                    project = current
                    screen = .preview
                    await finishExport(project: current.projectId, revision: receipt.revisionId, build: build)
                    return
                }
                guard receipt.buildId == nil else { throw ClientError.changedProject }
                try await loadStoryboard(current, newProject: true)
            case .revise:
                try await loadStoryboard(current, newProject: false)
            case .build:
                progress = "Loading validated animation…"
                animation = try await client.artifact(.animation, path: current.links.animation, hash: current.animationSha256,
                    duration: current.motionDirection.map { Double($0.durationSeconds) } ?? 10)
                project = current
                video = nil
                screen = .preview
                if current.motionDirection != nil, let build = current.currentBuildId {
                    await finishExport(project: current.projectId, revision: receipt.revisionId, build: build)
                    return
                }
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

    private func finishExport(project: String, revision: String, build: String) async {
        let export = Pending(action: .export(project: project, revision: revision, build: build))
        pending = export
        progress = export.action.progress
        await run(export)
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
        let deadline = ContinuousClock.now + .seconds(600)
        while ContinuousClock.now < deadline {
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
        return "Could not reach the local service. Check that the Mac service is running and reachable, then retry."
    }
}
