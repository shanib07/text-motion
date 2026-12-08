import WebKit

@MainActor
final class FormaModeler: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    private var view: WKWebView?
    private var timeout: Task<Void, Never>?
    private var reply: CheckedContinuation<String, Error>?

    enum Failure: LocalizedError {
        case modeling(String)

        var errorDescription: String? {
            switch self {
            case .modeling(let message): "Forma could not build the 3D model. \(message)"
            }
        }
    }

    func build(_ program: String) async throws -> String {
        let page = try workerPage(program)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { reply in
                self.reply = reply
                let config = WKWebViewConfiguration()
                config.websiteDataStore = .nonPersistent()
                config.userContentController.add(self, name: "formaResult")
                let view = WKWebView(frame: .zero, configuration: config)
                self.view = view
                view.navigationDelegate = self
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(15)) } catch { return }
                    self?.finish(.failure(Failure.modeling("The model took too long. Simplify the geometry.")))
                }
                if view.loadHTMLString(page, baseURL: nil) == nil {
                    finish(.failure(Failure.modeling("The modeling page could not open.")))
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    private func workerPage(_ program: String) throws -> String {
        guard let wasmURL = Bundle.main.url(forResource: "forma", withExtension: "wasm"),
              let engineURL = Bundle.main.url(forResource: "forma-engine", withExtension: "mjs") else {
            throw SceneError.resources
        }
        let wasm = try Data(contentsOf: wasmURL).base64EncodedString()
        let engine = try String(contentsOf: engineURL, encoding: .utf8)
        let worker = engine + """

        self.onmessage = async ({data}) => {
            try {
                const glb = await buildFormaGlb(data.program, data.wasm);
                const chunks = [];
                for (let offset = 0; offset < glb.length; offset += 16384) {
                    chunks.push(String.fromCharCode(...glb.subarray(offset, offset + 16384)));
                }
                self.postMessage({glb: btoa(chunks.join(''))});
            } catch (error) {
                self.postMessage({error: String(error.message || error).slice(0, 450)});
            }
        };
        """
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' blob: 'wasm-unsafe-eval'; worker-src blob:">
        <script>
        const report = result => window.webkit.messageHandlers.formaResult.postMessage(result);
        try {
            const source = new Blob([\(try literal(worker))], {type: 'text/javascript'});
            const url = URL.createObjectURL(source);
            const worker = new Worker(url, {type: 'module'});
            worker.onmessage = event => {
                URL.revokeObjectURL(url);
                worker.terminate();
                report(event.data);
            };
            worker.onerror = () => report({error: 'The modeling worker could not run.'});
            const wasm = Uint8Array.from(atob('\(wasm)'), symbol => symbol.charCodeAt(0)).buffer;
            worker.postMessage({wasm, program: \(try literal(program))}, [wasm]);
        } catch (error) {
            report({error: String(error.message || error)});
        }
        </script></head><body></body></html>
        """
    }

    private func literal(_ text: String) throws -> String {
        String(decoding: try JSONEncoder().encode(text), as: UTF8.self)
            .replacingOccurrences(of: "<", with: "\\u003c")
    }

    private func finish(_ result: Result<String, Error>) {
        guard let reply else { return }
        self.reply = nil
        timeout?.cancel()
        timeout = nil
        view?.configuration.userContentController.removeScriptMessageHandler(forName: "formaResult")
        view?.navigationDelegate = nil
        view?.stopLoading()
        view = nil
        reply.resume(with: result)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let result = message.body as? [String: String] else { return }
        if let glb = result["glb"], !glb.isEmpty, glb.utf8.count <= 5_592_408 {
            finish(.success(glb))
        } else {
            finish(.failure(Failure.modeling(result["error"] ?? "The worker returned no usable GLB.")))
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(.failure(Failure.modeling("The modeling process closed before exporting the mesh.")))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }
}
