import SwiftUI
import WebKit

struct HyperMotionWebView: UIViewRepresentable {
    let page: HyperMotionPage
    let audio: HyperMotionAudio
    var nativeControls = false
    let onResult: @MainActor (Result<Void, any Error>) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(page: page, validate: false, nativeControls: nativeControls, audio: audio, onResult: onResult)
    }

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
        try await coordinator.waitForLoad(view)
    }

    @MainActor
    static func capture(_ page: HyperMotionPage, canvas: CGSize, in window: UIWindow,
                        render: (WKWebView) async throws -> Void) async throws {
        let scale = min(window.bounds.width / canvas.width, window.bounds.height / canvas.height)
        let frame = CGRect(x: 0, y: 0, width: floor(canvas.width * scale), height: floor(canvas.height * scale))
        let coordinator = Coordinator(page: page, validate: false, onResult: { _ in })
        let view = coordinator.makeView(frame: frame)
        view.overrideUserInterfaceStyle = window.rootViewController?.traitCollection.userInterfaceStyle
            ?? window.traitCollection.userInterfaceStyle
        view.accessibilityElementsHidden = true
        view.isUserInteractionEnabled = false
        if #available(iOS 26.0, *) {
            // WKWebView snapshots on device include the scroll-view edge effects.
            view.scrollView.topEdgeEffect.isHidden = true
            view.scrollView.bottomEdgeEffect.isHidden = true
            view.scrollView.leftEdgeEffect.isHidden = true
            view.scrollView.rightEdgeEffect.isHidden = true
        }
        // Keep this WebView in the window for rendering, outside the layout that moves during export.
        window.insertSubview(view, at: 0)
        defer {
            coordinator.stop(view)
            view.removeFromSuperview()
        }
        try await coordinator.waitForLoad(view)
        try await render(view)
    }

    @MainActor
    static func thumbnail(_ page: HyperMotionPage, in window: UIWindow) async throws -> Data {
        var image: UIImage?
        try await capture(page, canvas: CGSize(width: page.requestedFormat.width, height: page.requestedFormat.height),
                          in: window) { view in
            let result = try await view.callAsyncJavaScript("""
                const rect = await window.hyperMotionCapture.begin();
                const player = document.querySelector('hyperframes-player');
                await window.hyperMotionCapture.frame(player.duration * 0.45);
                await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
                return rect;
                """, contentWorld: .page)
            guard let rect = result as? [String: Double], let x = rect["x"], let y = rect["y"],
                  let width = rect["width"], let height = rect["height"], width > 0, height > 0 else {
                throw HyperMotionPage.Failure(message: "The preview frame could not be captured.")
            }
            let configuration = WKSnapshotConfiguration()
            configuration.rect = CGRect(x: x, y: y, width: width, height: height)
            configuration.snapshotWidth = NSNumber(value: min(540 / max(1, view.traitCollection.displayScale), width))
            image = try await view.takeSnapshot(configuration: configuration)
        }
        guard let data = image?.jpegData(compressionQuality: 0.84) else {
            throw HyperMotionPage.Failure(message: "The preview image could not be saved.")
        }
        return data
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
        let nativeControls: Bool
        var onResult: @MainActor (Result<Void, any Error>) -> Void
        private weak var audio: HyperMotionAudio?
        private var task: Task<Void, Never>?
        private var timeout: Task<Void, Never>?
        private var allowShell = false
        private var allowComposition = false
        private var finished = false

        init(page: HyperMotionPage, validate: Bool, nativeControls: Bool = false, audio: HyperMotionAudio? = nil,
             onResult: @escaping @MainActor (Result<Void, any Error>) -> Void) {
            self.page = page
            self.validate = validate
            self.nativeControls = nativeControls
            self.audio = audio
            self.onResult = onResult
        }

        func makeView(frame: CGRect = CGRect(x: 0, y: 0, width: 320, height: 568)) -> WKWebView {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.allowsInlineMediaPlayback = true
            configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
            if audio != nil { configuration.userContentController.add(self, name: "hyperMotionPlayback") }
            let view = WKWebView(frame: frame, configuration: configuration)
            view.navigationDelegate = self
            view.accessibilityIdentifier = "HyperMotion player"
            view.scrollView.isScrollEnabled = false
            view.scrollView.contentInsetAdjustmentBehavior = .never
            return view
        }

        func waitForLoad(_ view: WKWebView) async throws {
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                    onResult = { continuation.resume(with: $0) }
                    load(view)
                }
            } onCancel: {
                Task { @MainActor in self.finish(.failure(CancellationError())) }
            }
        }

        func load(_ view: WKWebView) {
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                self?.fail("The offline HyperFrames player timed out.")
            }
            task = Task {
                do {
                    let document = try HyperMotionPage.playerDocument(nativeControls: nativeControls)
                    guard let list = try await WKContentRuleListStore.default()
                        .compileContentRuleList(forIdentifier: "text-motion-hypermotion-offline", encodedContentRuleList: Self.rules)
                    else {
                        fail("HyperMotion could not initialize its offline WebView.")
                        return
                    }
                    guard !Task.isCancelled, !finished else { return }
                    view.configuration.userContentController.add(list)
                    allowShell = true
                    if view.loadHTMLString(document, baseURL: nil) == nil {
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
            if finished, audio != nil {
                onResult(.failure(HyperMotionPage.Failure(message: "The offline player stopped. Try reloading the preview.")))
                return
            }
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
