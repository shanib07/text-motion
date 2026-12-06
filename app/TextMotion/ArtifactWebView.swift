import SwiftUI
import WebKit

struct ArtifactWebView: UIViewRepresentable {
    enum State: Equatable { case ready, failed }

    let artifact: HTMLArtifact
    var playback: PreviewPlayback? = nil
    var audio: SceneAudioExport? = nil
    let onState: @MainActor (State) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = artifact.kind != .storyboard
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        if artifact.kind == .scene || (artifact.kind == .document && playback != nil) {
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
        private let audio: SceneAudioExport?
        var onState: @MainActor (State) -> Void
        private var task: Task<Void, Never>?
        private var navigation: WKNavigation?
        private var allowInitialLoad = false
        private var stopped = false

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
            if !stopped, self.navigation === navigation { onState(.failed) }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            if !stopped, self.navigation === navigation { onState(.failed) }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard !stopped else { return }
            task?.cancel()
            playback?.detach(webView)
            audio?.detach(webView)
            onState(.failed)
        }
    }
}
