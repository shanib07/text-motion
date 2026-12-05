import SwiftUI
import WebKit

@MainActor
@Observable
final class PreviewPlayback {
    private(set) var duration = 10.0
    private(set) var position = 0.0
    private(set) var isReady = false
    private(set) var isPlaying = false
    private(set) var error: String?

    @ObservationIgnored private weak var view: WKWebView?
    @ObservationIgnored private var poll: Task<Void, Never>?
    private var seeking: Task<Void, Never>?
    @ObservationIgnored private var desiredPosition: Double?
    private var isToggling = false

    var canToggle: Bool { isReady && !isToggling && seeking == nil }

    func attach(_ view: WKWebView, duration: Double) {
        self.view = view
        self.duration = duration
        position = 0
        isReady = true
        error = nil
    }

    func detach(_ view: WKWebView) {
        guard self.view === view else { return }
        poll?.cancel()
        seeking?.cancel()
        poll = nil
        seeking = nil
        desiredPosition = nil
        view.evaluateJavaScript("window.preview?.pause()")
        self.view = nil
        isReady = false
        isPlaying = false
        isToggling = false
    }

    func toggle() {
        guard canToggle, let view else { return }
        isToggling = true
        let shouldPlay = !isPlaying
        poll?.cancel()
        Task {
            defer { if self.view === view { isToggling = false } }
            do {
                let body = shouldPlay ? "window.preview.play();" : "window.preview.pause();"
                let result = try await view.callAsyncJavaScript(body + " return window.preview.currentTime();", contentWorld: .page)
                guard self.view === view, let seconds = result as? Double else { return }
                position = seconds
                isPlaying = shouldPlay
                if shouldPlay { followClock(in: view) }
            } catch {
                if self.view === view { fail() }
            }
        }
    }

    func seek(to seconds: Double) {
        guard isReady, !isToggling, let view else { return }
        position = seconds
        desiredPosition = seconds
        poll?.cancel()
        isPlaying = false
        guard seeking == nil else { return }
        seeking = Task {
            defer { if self.view === view { seeking = nil } }
            while let target = desiredPosition, !Task.isCancelled, self.view === view {
                desiredPosition = nil
                do {
                    _ = try await view.callAsyncJavaScript("return window.preview.seek(seconds);",
                        arguments: ["seconds": target], contentWorld: .page)
                } catch {
                    if self.view === view { fail() }
                    return
                }
            }
        }
    }

    private func followClock(in view: WKWebView) {
        poll = Task {
            while !Task.isCancelled && self.view === view {
                do {
                    try await Task.sleep(for: .milliseconds(100))
                    let result = try await view.callAsyncJavaScript("return window.preview.currentTime();", contentWorld: .page)
                    guard !Task.isCancelled, self.view === view, let seconds = result as? Double else { return }
                    position = seconds
                    if seconds >= duration {
                        isPlaying = false
                        return
                    }
                } catch is CancellationError {
                    return
                } catch {
                    if self.view === view { fail() }
                    return
                }
            }
        }
    }

    private func fail() {
        isReady = false
        isPlaying = false
        desiredPosition = nil
        error = "The animation controls stopped responding. Reload the preview to continue."
    }
}

struct ArtifactWebView: UIViewRepresentable {
    enum State: Equatable { case ready, failed }

    let artifact: HTMLArtifact
    var playback: PreviewPlayback? = nil
    let onState: @MainActor (State) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = artifact.kind != .storyboard
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        if artifact.kind == .scene {
            configuration.userContentController.addUserScript(WKUserScript(
                source: "window.textMotionNative = true;", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.isScrollEnabled = artifact.kind == .storyboard || artifact.kind == .document
        view.scrollView.contentInsetAdjustmentBehavior = .never
        context.coordinator.load(in: view)
        return view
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
        var onState: @MainActor (State) -> Void
        private var task: Task<Void, Never>?
        private var navigation: WKNavigation?
        private var allowInitialLoad = false
        private var stopped = false

        init(_ wrapper: ArtifactWebView) {
            artifact = wrapper.artifact
            playback = wrapper.playback
            onState = wrapper.onState
        }

        func load(in webView: WKWebView) {
            task = Task {
                do {
                    let store = WKContentRuleListStore.default()
                    let list = try await store?.compileContentRuleList(forIdentifier: "text-motion-offline", encodedContentRuleList: Self.rules)
                    guard !Task.isCancelled, !stopped else { return }
                    guard let list else { onState(.failed); return }
                    webView.configuration.userContentController.add(list)
                    allowInitialLoad = true
                    navigation = webView.loadHTMLString(artifact.source, baseURL: nil)
                    if navigation == nil { onState(.failed) }
                } catch {
                    if !stopped { onState(.failed) }
                }
            }
        }

        func stop(_ webView: WKWebView) {
            stopped = true
            task?.cancel()
            webView.navigationDelegate = nil
            playback?.detach(webView)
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
            guard let playback else { onState(.ready); return }
            task = Task {
                do {
                    let prepare = artifact.kind == .scene ? "return await window.textMotionPrepare();" : """
                    await Promise.race([window.ready, new Promise((_, reject) => setTimeout(() => reject(new Error('Preview timed out')), 8000))]);
                    return window.TOTAL;
                    """
                    let result = try await webView.callAsyncJavaScript(prepare, contentWorld: .page)
                    guard !Task.isCancelled, !stopped else { return }
                    guard let duration = result as? Double, duration.isFinite,
                          artifact.duration == nil || duration == artifact.duration else { onState(.failed); return }
                    playback.attach(webView, duration: duration)
                    onState(.ready)
                } catch {
                    if !stopped { onState(.failed) }
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            if !stopped, self.navigation === navigation { onState(.failed) }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            if !stopped, self.navigation === navigation { onState(.failed) }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard !stopped else { return }
            playback?.detach(webView)
            onState(.failed)
        }
    }
}
