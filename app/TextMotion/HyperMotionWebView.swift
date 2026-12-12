import SwiftUI
import WebKit

struct HyperMotionWebView: UIViewRepresentable {
    let page: HyperMotionPage
    let audio: HyperMotionAudio
    let onResult: @MainActor (Result<Void, any Error>) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(page: page, validate: false, audio: audio, onResult: onResult) }

    func makeUIView(context: Context) -> WKWebView {
        let view = context.coordinator.makeView()
        context.coordinator.load(view)
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.onResult = onResult
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.stop(uiView)
    }

    @MainActor
    static func validate(_ page: HyperMotionPage) async throws {
        let coordinator = Coordinator(page: page, validate: true, onResult: { _ in })
        let view = coordinator.makeView()
        defer { coordinator.stop(view) }
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                coordinator.onResult = { continuation.resume(with: $0) }
                coordinator.load(view)
            }
        } onCancel: {
            Task { @MainActor in coordinator.finish(.failure(CancellationError())) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        private static let rules = """
        [
          {"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^file://"},"action":{"type":"block"}}
        ]
        """
        let page: HyperMotionPage
        let validate: Bool
        var onResult: @MainActor (Result<Void, any Error>) -> Void
        private weak var audio: HyperMotionAudio?
        private var task: Task<Void, Never>?
        private var timeout: Task<Void, Never>?
        private var allowShell = false
        private var allowComposition = false
        private var finished = false

        init(page: HyperMotionPage, validate: Bool, audio: HyperMotionAudio? = nil,
             onResult: @escaping @MainActor (Result<Void, any Error>) -> Void) {
            self.page = page
            self.validate = validate
            self.audio = audio
            self.onResult = onResult
        }

        func makeView() -> WKWebView {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.allowsInlineMediaPlayback = true
            configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
            if audio != nil { configuration.userContentController.add(self, name: "hyperMotionPlayback") }
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 568), configuration: configuration)
            view.navigationDelegate = self
            view.accessibilityIdentifier = "HyperMotion player"
            view.scrollView.isScrollEnabled = false
            view.scrollView.contentInsetAdjustmentBehavior = .never
            return view
        }

        func load(_ view: WKWebView) {
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                self?.fail("The offline HyperFrames player timed out.")
            }
            task = Task {
                do {
                    let resources = try HyperMotionPage.browserResources.get()
                    guard let list = try await WKContentRuleListStore.default()
                        .compileContentRuleList(forIdentifier: "text-motion-hypermotion-offline", encodedContentRuleList: Self.rules)
                    else {
                        fail("HyperMotion could not initialize its offline WebView.")
                        return
                    }
                    guard !Task.isCancelled, !finished else { return }
                    view.configuration.userContentController.add(list)
                    allowShell = true
                    if view.loadHTMLString(resources.shell, baseURL: nil) == nil {
                        fail("HyperMotion could not load the player.")
                    }
                } catch {
                    finish(.failure(error))
                }
            }
        }

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            switch (action.targetFrame?.isMainFrame, action.request.url?.absoluteString) {
            case (true, "about:blank") where allowShell:
                allowShell = false
                return .allow
            case (false, "about:srcdoc") where allowComposition:
                allowComposition = false
                return .allow
            case (false, "about:blank") where !finished:
                return .allow
            default:
                return .cancel
            }
        }

        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
            guard !finished else { return }
            task = Task {
                do {
                    let resources = try HyperMotionPage.browserResources.get()
                    let assets = Dictionary(uniqueKeysWithValues: page.attachments.enumerated().map { index, image in
                        (HyperMotionPage.assetPath(index), "data:image/png;base64," + image.data.base64EncodedString())
                    })
                    allowComposition = true
                    let result = try await view.callAsyncJavaScript(
                        """
                        try { return JSON.stringify({ timeline: await loadHyperMotion(source, assets, libraries, validate) }); }
                        catch (error) { return JSON.stringify({ error: String(error?.message || error).slice(0, 1000) }); }
                        """,
                        arguments: ["source": page.source, "assets": assets, "validate": validate,
                                    "libraries": ["runtime": resources.runtime, "gsap": resources.gsap,
                                                  "imports": resources.imports]],
                        contentWorld: .page)
                    guard !Task.isCancelled, !finished else { return }
                    struct LoadResult: Decodable {
                        let timeline: HyperMotionAudio.Timeline?
                        let error: String?
                    }
                    let response = try JSONDecoder().decode(LoadResult.self, from: Data((result as? String ?? "").utf8))
                    guard let timeline = response.timeline else {
                        fail(response.error ?? "The HyperFrames player returned an invalid check result.")
                        return
                    }
                    audio?.attach(view, page: page, timeline: timeline)
                    finish(.success(()))
                } catch {
                    finish(.failure(error))
                }
            }
        }

        func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
            audio?.detach(view)
            fail("The offline HyperFrames browser stopped while running the composition.")
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let view = message.webView,
                  let state = message.body as? [String: Any], let time = state["time"] as? Double,
                  let paused = state["paused"] as? Bool, let rate = state["rate"] as? Double,
                  let volume = state["volume"] as? Double else { return }
            audio?.follow(view, time: time, paused: paused, rate: rate, volume: volume)
        }

        func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            finish(.failure(error))
        }

        func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            finish(.failure(error))
        }

        func finish(_ result: Result<Void, any Error>) {
            guard !finished else { return }
            finished = true
            timeout?.cancel()
            onResult(result)
        }

        private func fail(_ message: String) {
            finish(.failure(HyperMotionPage.Failure(message: message)))
        }

        func stop(_ view: WKWebView) {
            finished = true
            timeout?.cancel()
            task?.cancel()
            audio?.detach(view)
            view.configuration.userContentController.removeScriptMessageHandler(forName: "hyperMotionPlayback")
            view.navigationDelegate = nil
            view.stopLoading()
        }
    }
}
