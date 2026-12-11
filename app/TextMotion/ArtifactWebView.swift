import SwiftUI
import WebKit

struct ArtifactWebView: UIViewRepresentable {
    enum State: Equatable { case ready, failed }

    struct SceneValidationError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    let artifact: HTMLArtifact
    var playback: PreviewPlayback? = nil
    var audio: SceneAudioExport? = nil
    let onState: @MainActor (State) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let view = makeWebView(coordinator: context.coordinator)
        context.coordinator.load(in: view)
        return view
    }

    private func makeWebView(coordinator: Coordinator, validating: Bool = false) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = artifact.kind != .storyboard
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        if artifact.kind == .scene || (artifact.kind == .document && playback != nil) {
            let flags = validating ? "window.textMotionNative = true; window.textMotionValidating = true;"
                                   : "window.textMotionNative = true;"
            configuration.userContentController.addUserScript(WKUserScript(
                source: flags, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.isScrollEnabled = artifact.kind == .storyboard || artifact.kind == .document
        view.scrollView.contentInsetAdjustmentBehavior = .never
        return view
    }

    @MainActor
    static func validateScene(_ artifact: HTMLArtifact, storyboard: SceneStoryboard) async throws {
        let wrapper = Self(artifact: artifact, onState: { _ in })
        let coordinator = wrapper.makeCoordinator()
        let view = wrapper.makeWebView(coordinator: coordinator, validating: true)
        let timeout = Task { [weak coordinator] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            coordinator?.finishValidation(.failure(SceneValidationError(message: "Animation validation exceeded 30 seconds. Simplify initialization or per-frame drawing.")))
        }
        defer {
            timeout.cancel()
            coordinator.stop(view)
        }
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { reply in
                coordinator.validation = (storyboard.shots.map(\.start), reply)
                coordinator.load(in: view)
            }
        } onCancel: {
            Task { @MainActor in coordinator.finishValidation(.failure(CancellationError())) }
        }
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.onState = onState
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.stop(uiView)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private static let rules = """
        [
          {"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^file://"},"action":{"type":"block"}}
        ]
        """

        private let artifact: HTMLArtifact
        private let playback: PreviewPlayback?
        private let audio: SceneAudioExport?
        var onState: @MainActor (State) -> Void
        private var task: Task<Void, Never>?
        private var navigation: WKNavigation?
        private var allowInitialLoad = false
        private var stopped = false
        var validation: (shotStarts: [Double], reply: CheckedContinuation<Void, Error>)?

        private var playbackScript: String {
            switch artifact.kind {
            case .scene:
                "return await window.textMotionPreparePreview();"
            case .document:
                "return await window.textMotionPrepareDocument();"
            case .animation, .storyboard:
                """
                await Promise.race([window.ready, new Promise((_, reject) => setTimeout(() => reject(new Error('Preview timed out')), 8000))]);
                return window.TOTAL;
                """
            }
        }

        init(_ wrapper: ArtifactWebView) {
            artifact = wrapper.artifact
            playback = wrapper.playback
            audio = wrapper.audio
            onState = wrapper.onState
        }

        func load(in webView: WKWebView) {
            task = Task {
                do {
                    let store = WKContentRuleListStore.default()
                    let list = try await store?.compileContentRuleList(forIdentifier: "text-motion-offline", encodedContentRuleList: Self.rules)
                    guard !Task.isCancelled, !stopped else { return }
                    guard let list else { fail(); return }
                    webView.configuration.userContentController.add(list)
                    allowInitialLoad = true
                    navigation = webView.loadHTMLString(artifact.source, baseURL: nil)
                    if navigation == nil { fail() }
                } catch {
                    if !stopped { fail(error.localizedDescription) }
                }
            }
        }

        func finishValidation(_ result: Result<Void, Error>) {
            guard let validation else { return }
            self.validation = nil
            validation.reply.resume(with: result)
        }

        private func fail(_ message: String = "The offline browser could not load the HTML scene.") {
            if validation != nil { finishValidation(.failure(SceneValidationError(message: message))) }
            else { onState(.failed) }
        }

        func stop(_ webView: WKWebView) {
            stopped = true
            task?.cancel()
            webView.navigationDelegate = nil
            playback?.detach(webView)
            audio?.detach(webView)
            webView.stopLoading()
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            let address = action.request.url?.absoluteString
            if allowInitialLoad, action.targetFrame?.isMainFrame == true, address == "about:blank" {
                allowInitialLoad = false
                return .allow
            }
            return .cancel
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !stopped, self.navigation === navigation else { return }
            allowInitialLoad = false
            if let validation {
                task = Task {
                    do {
                        let result = try await webView.callAsyncJavaScript(
                            "return await window.textMotionValidateScene(duration, shotStarts);",
                            arguments: ["duration": artifact.duration ?? 0, "shotStarts": validation.shotStarts], contentWorld: .page)
                        guard !stopped, self.validation != nil else { return }
                        if let diagnostic = result as? String, diagnostic.isEmpty {
                            finishValidation(.success(()))
                        } else {
                            fail((result as? String) ?? "The HTML did not report a valid animation check.")
                        }
                    } catch {
                        if !stopped, self.validation != nil { fail(error.localizedDescription) }
                    }
                }
                return
            }
            guard let playback else {
                audio?.attach(webView, artifactID: artifact.id)
                onState(.ready)
                return
            }
            task = Task {
                do {
                    let result = try await webView.callAsyncJavaScript(playbackScript, contentWorld: .page)
                    guard !Task.isCancelled, !stopped else { return }
                    guard let duration = result as? Double, duration.isFinite,
                          artifact.duration == nil || duration == artifact.duration else { onState(.failed); return }
                    let hasTimeline = artifact.kind != .document || duration != 0
                    if hasTimeline { playback.attach(webView, duration: duration) }
                    audio?.attach(webView, artifactID: artifact.id, playback: hasTimeline ? playback : nil)
                    onState(.ready)
                    if artifact.kind == .document && hasTimeline { playback.toggle() }
                } catch {
                    if !Task.isCancelled && !stopped { onState(.failed) }
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            if !stopped, self.navigation === navigation { fail(error.localizedDescription) }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            if !stopped, self.navigation === navigation { fail(error.localizedDescription) }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard !stopped else { return }
            task?.cancel()
            playback?.detach(webView)
            audio?.detach(webView)
            fail("The offline browser stopped while running the animation.")
        }
    }
}
