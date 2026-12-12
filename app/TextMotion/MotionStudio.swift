import SwiftUI

struct StudioConnection: Equatable {
    let provider: SceneProvider
    let workspace: String
}

struct StudioProject: Codable, Identifiable {
    enum State: String, Codable { case generating, ready, failed, cancelled }

    let id: UUID
    let title: String
    let brief: String
    let format: HyperMotionFormat
    let createdAt: Date
    var state: State
    var compositionID: UUID?
    var revisionOf: UUID?
    var revisionNotes: String?
    var error: String?
}

@MainActor
@Observable
final class MotionStudio {
    private(set) var projects: [StudioProject] = []
    private(set) var activeID: UUID?
    private(set) var selectedID: UUID?
    private(set) var page: HyperMotionPage?
    private(set) var thumbnailIDs: Set<UUID> = []
    private(set) var workflow = SceneWorkflow()
    var message: String?

    @ObservationIgnored private var workflowProject: UUID?
    @ObservationIgnored private var runConnection: StudioConnection?
    @ObservationIgnored private var thumbnailTasks: [UUID: Task<Void, Never>] = [:]

    private let root: URL
    private let files = FileManager.default

    init() {
        let support = URL.applicationSupportDirectory
        #if DEBUG && targetEnvironment(simulator)
        if SceneAPI.fixturePort != nil {
            root = support.appending(path: "Editrr-Test", directoryHint: .isDirectory)
        } else {
            root = support.appending(path: "Editrr", directoryHint: .isDirectory)
        }
        #else
        root = support.appending(path: "Editrr", directoryHint: .isDirectory)
        #endif

        let folders = (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for folder in folders {
            guard let id = UUID(uuidString: folder.lastPathComponent),
                  var project = try? read(StudioProject.self, from: recordURL(id)), project.id == id else { continue }
            if project.state == .generating {
                project.state = .failed
                project.error = "Generation was interrupted. Tap Retry to continue."
                try? write(project, to: recordURL(id))
            }
            projects.append(project)
            if let compositionID = project.compositionID, files.fileExists(atPath: thumbnailURL(id, compositionID).path) {
                thumbnailIDs.insert(compositionID)
            }
        }
        projects.sort { $0.createdAt > $1.createdAt }
    }

    var selection: StudioProject? {
        projects.first { $0.id == selectedID }
    }

    var progress: (String, Double) {
        switch workflow.hyperMotionRun?.state {
        case .connected: ("Connecting to the studio", 0.19)
        case .planning: ("Planning your animation", 0.36)
        case .building: ("Building your animation", 0.68)
        case .waitingForPreview: ("Waiting to check playback", 0.82)
        case .checking: ("Checking playback", 0.92)
        case .ready: ("Motion ready", 1)
        default: ("Starting generation", 0.08)
        }
    }

    func generate(_ inputs: ProjectInputs, format: HyperMotionFormat, connection: StudioConnection) {
        guard activeID == nil else { return }
        let title = inputs.brief.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Untitled motion"
        let project = StudioProject(id: UUID(), title: String(title.prefix(80)), brief: inputs.brief,
                                    format: format, createdAt: .now, state: .generating)
        do {
            try write(inputs, to: inputsURL(project.id))
            try commit(project)
            selectedID = project.id
            page = nil
            start(project, connection: connection) {
                workflow.hyperMotion(inputs: inputs, provider: connection.provider, workspace: connection.workspace,
                                     format: format)
            }
        } catch {
            message = error.localizedDescription
        }
    }

    func open(_ project: StudioProject, connection: StudioConnection) {
        selectedID = project.id
        page = nil
        guard project.compositionID != nil else { return }
        do {
            let restored = try loadPage(project, connection: connection)
            page = restored
            makeThumbnail(for: restored, projectID: project.id)
        } catch {
            message = "This project could not be opened. \(error.localizedDescription)"
        }
    }

    func close() {
        selectedID = nil
        page = nil
    }

    func delete(_ project: StudioProject) {
        guard activeID != project.id, let index = projects.firstIndex(where: { $0.id == project.id }) else { return }
        do {
            try files.removeItem(at: folder(project.id))
        } catch CocoaError.fileNoSuchFile {
            // The project folder is already gone.
        } catch {
            message = "This project could not be deleted. \(error.localizedDescription)"
            return
        }

        if let compositionID = projects[index].compositionID {
            thumbnailTasks[compositionID]?.cancel()
            thumbnailIDs.remove(compositionID)
        }
        if workflowProject == project.id {
            workflow = SceneWorkflow()
            workflowProject = nil
            runConnection = nil
        }
        if selectedID == project.id { close() }
        projects.remove(at: index)
    }

    func revise(_ notes: String, connection: StudioConnection) {
        guard activeID == nil, var project = selection, page != nil else { return }
        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !notes.isEmpty else { return }
        project.revisionNotes = notes
        resume(project, connection: connection, reuseRequest: false)
    }

    func retry(_ project: StudioProject, connection: StudioConnection) {
        resume(project, connection: connection, reuseRequest: true)
    }

    func cancel() { workflow.cancel() }

    private func resume(_ project: StudioProject, connection: StudioConnection, reuseRequest: Bool) {
        guard activeID == nil else { return }
        do {
            let inputs = try read(ProjectInputs.self, from: inputsURL(project.id))
            let current = try project.compositionID.map { _ in try loadPage(project, connection: connection, inputs: inputs) }
            let canReuse = reuseRequest && workflowProject == project.id && runConnection == connection
                && workflow.hyperMotionRun != nil && (project.revisionNotes == nil || workflow.canRetryHyperMotionRevision)
            var updated = project
            updated.state = .generating
            updated.error = nil
            try commit(updated)
            start(updated, connection: connection, reuseWorkflow: canReuse) {
                if canReuse {
                    workflow.sendHyperMotionRequest(repair: workflow.hyperMotionRun?.hyperMotionRepair != nil)
                } else if let current, let notes = updated.revisionNotes {
                    workflow.restoreHyperMotion(current)
                    workflow.reviseHyperMotion(notes, displayedID: current.id)
                } else {
                    workflow.hyperMotion(inputs: inputs, provider: connection.provider, workspace: connection.workspace,
                                         format: updated.format)
                }
            }
        } catch {
            message = error.localizedDescription
        }
    }

    private func start(_ project: StudioProject, connection: StudioConnection, reuseWorkflow: Bool = false, request: () -> Void) {
        if !reuseWorkflow { workflow = SceneWorkflow() }
        activeID = project.id
        workflowProject = project.id
        runConnection = connection
        request()
        Task {
            await workflow.waitForHyperMotion()
            finish(project, workflow: workflow)
        }
    }

    private func finish(_ project: StudioProject, workflow: SceneWorkflow) {
        defer { activeID = nil }
        let run = workflow.hyperMotionRun
        var updated = project
        if run?.state == .ready, let generated = workflow.hyperMotionPage, generated.id != project.compositionID {
            do {
                try Data(generated.source.utf8).write(to: sourceURL(project.id, generated.id), options: .atomic)
                updated.compositionID = generated.id
                updated.revisionOf = generated.revisionOf
                updated.revisionNotes = nil
                updated.state = .ready
                updated.error = nil
                try commit(updated)
                if selectedID == project.id { page = generated }
                if let previous = project.compositionID {
                    thumbnailTasks[previous]?.cancel()
                    thumbnailIDs.remove(previous)
                    try? files.removeItem(at: sourceURL(project.id, previous))
                    try? files.removeItem(at: thumbnailURL(project.id, previous))
                }
                makeThumbnail(for: generated, projectID: project.id)
                return
            } catch {
                updated = project
                updated.error = "The animation could not be saved. \(error.localizedDescription)"
            }
        } else {
            updated.error = run?.error
        }
        updated.state = run?.state == .cancelled ? .cancelled : .failed
        do {
            try commit(updated)
        } catch {
            updateList(updated)
            message = error.localizedDescription
        }
    }

    func thumbnail(for project: StudioProject) -> UIImage? {
        guard let id = project.compositionID, thumbnailIDs.contains(id) else { return nil }
        return UIImage(contentsOfFile: thumbnailURL(project.id, id).path)
    }

    private func makeThumbnail(for page: HyperMotionPage, projectID: UUID) {
        let id = page.id
        guard !thumbnailIDs.contains(id), thumbnailTasks[id] == nil,
              let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })?.keyWindow else { return }
        thumbnailTasks[id] = Task {
            defer { thumbnailTasks[id] = nil }
            do {
                let data = try await HyperMotionWebView.thumbnail(page, in: window)
                try Task.checkCancellation()
                guard projects.first(where: { $0.id == projectID })?.compositionID == id else { return }
                try data.write(to: thumbnailURL(projectID, id), options: .atomic)
                thumbnailIDs.insert(id)
            } catch {
                // A thumbnail can be retried the next time the project opens.
            }
        }
    }

    func audioFolder(_ id: UUID) -> URL {
        folder(id).appending(path: "Audio", directoryHint: .isDirectory)
    }

    private func loadPage(_ project: StudioProject, connection: StudioConnection, inputs: ProjectInputs? = nil) throws -> HyperMotionPage {
        guard let compositionID = project.compositionID else { throw CocoaError(.fileNoSuchFile) }
        let inputs = try inputs ?? read(ProjectInputs.self, from: inputsURL(project.id))
        let source = try String(contentsOf: sourceURL(project.id, compositionID), encoding: .utf8)
        return HyperMotionPage(id: compositionID, source: source, requestedFormat: project.format, revisionOf: project.revisionOf,
                               attachments: inputs.attachments,
                               audioContext: .init(provider: connection.provider, workspace: connection.workspace,
                                                   brief: inputs.brief, exactCopy: inputs.exactCopy))
    }

    private func commit(_ project: StudioProject) throws {
        try write(project, to: recordURL(project.id))
        updateList(project)
    }

    private func updateList(_ project: StudioProject) {
        if let index = projects.firstIndex(where: { $0.id == project.id }) {
            projects[index] = project
        } else {
            projects.insert(project, at: 0)
        }
    }

    private func folder(_ id: UUID) -> URL { root.appending(path: id.uuidString, directoryHint: .isDirectory) }
    private func inputsURL(_ id: UUID) -> URL { folder(id).appending(path: "inputs.plist") }
    private func recordURL(_ id: UUID) -> URL { folder(id).appending(path: "project.plist") }
    private func sourceURL(_ id: UUID, _ composition: UUID) -> URL { folder(id).appending(path: "\(composition).html") }
    private func thumbnailURL(_ id: UUID, _ composition: UUID) -> URL { folder(id).appending(path: "\(composition).jpg") }

    private func read<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        try PropertyListDecoder().decode(type, from: Data(contentsOf: url))
    }

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}
