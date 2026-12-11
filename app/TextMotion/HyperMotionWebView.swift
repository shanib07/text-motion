import SwiftUI
import WebKit

struct HyperMotionWebView: UIViewRepresentable {
    let page: HyperMotionPage
    let onResult: @MainActor (Result<Void, any Error>) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(page: page, validate: false, onResult: onResult) }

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
    final class Coordinator: NSObject, WKNavigationDelegate {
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
        private var task: Task<Void, Never>?
        private var timeout: Task<Void, Never>?
        private var allowShell = false
        private var allowComposition = false
        private var finished = false

        init(page: HyperMotionPage, validate: Bool, onResult: @escaping @MainActor (Result<Void, any Error>) -> Void) {
            self.page = page
            self.validate = validate
            self.onResult = onResult
        }

        func makeView() -> WKWebView {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.allowsInlineMediaPlayback = true
            configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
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
                        try { await loadHyperMotion(source, assets, libraries, validate); return ""; }
                        catch (error) { return String(error?.message || error).slice(0, 1000); }
                        """,
                        arguments: ["source": page.source, "assets": assets, "validate": validate,
                                    "libraries": ["runtime": resources.runtime, "gsap": resources.gsap,
                                                  "imports": resources.imports]],
                        contentWorld: .page)
                    if let diagnostic = result as? String, diagnostic.isEmpty {
                        finish(.success(()))
                    } else {
                        fail((result as? String) ?? "The HyperFrames player returned an invalid check result.")
                    }
                } catch {
                    finish(.failure(error))
                }
            }
        }

        func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
            fail("The offline HyperFrames browser stopped while running the composition.")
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
            view.navigationDelegate = nil
            view.stopLoading()
        }
    }
}
