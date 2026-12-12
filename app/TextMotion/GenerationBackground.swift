import BackgroundTasks
import UIKit

@MainActor
final class GenerationBackground {
    private var assertion = UIBackgroundTaskIdentifier.invalid
    private var finishContinuedTask: ((Bool) -> Void)?
    private var reportProgress: ((Int64, String) -> Void)?
    private var requestID: String?
    private var isFinished = false
    private(set) var expired = false
    private var completedUnits: Int64 = 0
    private var subtitle = "Waiting for the AI provider"

    init(title: String, cancel: @escaping @MainActor () -> Void) {
        assertion = UIApplication.shared.beginBackgroundTask(withName: title) { [weak self] in
            self?.endAssertion()
        }
        #if !targetEnvironment(simulator)
        if #available(iOS 26, *), let bundleID = Bundle.main.bundleIdentifier {
            submit(identifier: "\(bundleID).generation.\(UUID().uuidString)", title: title, cancel: cancel)
        }
        #endif
    }

    @available(iOS 26, *)
    private func submit(identifier: String, title: String, cancel: @escaping @MainActor () -> Void) {
        let scheduler = BGTaskScheduler.shared
        guard scheduler.register(forTaskWithIdentifier: identifier, using: .main, launchHandler: { [weak self] task in
            MainActor.assumeIsolated {
                guard let self, !self.isFinished, let continued = task as? BGContinuedProcessingTask else {
                    task.setTaskCompleted(success: false)
                    return
                }
                continued.expirationHandler = { [weak self] in
                    Task { @MainActor in
                        guard let self, !self.isFinished else { return }
                        self.expired = true
                        cancel()
                        self.finish(success: false)
                    }
                }
                continued.progress.totalUnitCount = 3
                self.reportProgress = { units, subtitle in
                    continued.progress.completedUnitCount = units
                    continued.updateTitle(title, subtitle: subtitle)
                }
                self.finishContinuedTask = { success in
                    continued.setTaskCompleted(success: success)
                }
                self.reportProgress?(self.completedUnits, self.subtitle)
                self.endAssertion()
            }
        }) else { return }

        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
        request.strategy = .fail
        requestID = identifier
        Task {
            do {
                if #available(iOS 27, *) {
                    try await scheduler.submitTaskRequest(request)
                } else {
                    try scheduler.submit(request)
                }
                if isFinished { scheduler.cancel(taskRequestWithIdentifier: identifier) }
            } catch {
                requestID = nil
            }
        }
    }

    func update(_ units: Int64, subtitle: String) {
        guard units > completedUnits else { return }
        completedUnits = units
        self.subtitle = subtitle
        reportProgress?(units, subtitle)
    }

    func finish(success: Bool) {
        guard !isFinished else { return }
        isFinished = true
        if success { update(3, subtitle: "Response received") }
        if let finishContinuedTask { finishContinuedTask(success) }
        else if let requestID { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: requestID) }
        finishContinuedTask = nil
        reportProgress = nil
        endAssertion()
    }

    private func endAssertion() {
        guard assertion != .invalid else { return }
        UIApplication.shared.endBackgroundTask(assertion)
        assertion = .invalid
    }

    static func waitForForeground() async throws {
        // WebKit can suspend rendering while the application is in the background.
        while UIApplication.shared.applicationState == .background {
            try await Task.sleep(for: .milliseconds(500))
        }
        try Task.checkCancellation()
    }
}
