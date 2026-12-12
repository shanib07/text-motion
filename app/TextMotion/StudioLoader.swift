import SwiftUI
import WebKit

struct StudioLoader: UIViewRepresentable {
    enum Kind: String {
        case generation = "studio-generation-loader"
        case thumbnail = "studio-thumbnail-loader"
        case exporting = "studio-export-loader"
    }

    struct ExportProgress: Equatable {
        let percent: Int
        let phase: String
    }

    let kind: Kind
    var exportProgress: ExportProgress?
    var onReady: ((Bool) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
        if kind != .thumbnail { webView.navigationDelegate = context.coordinator }
        if let url = Bundle.main.url(forResource: kind.rawValue, withExtension: "html"),
           let html = try? String(contentsOf: url, encoding: .utf8) {
            webView.loadHTMLString(html, baseURL: nil)
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        guard kind != .thumbnail else { return }
        context.coordinator.update(exportProgress, onReady: onReady, in: uiView)
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.navigationDelegate = nil
        uiView.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private var ready = false
        private var current: ExportProgress?
        private var delivered: ExportProgress?
        private var onReady: ((Bool) -> Void)?

        func update(_ progress: ExportProgress?, onReady: ((Bool) -> Void)?, in webView: WKWebView) {
            current = progress
            self.onReady = onReady
            sendProgress(to: webView)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            delivered = nil
            sendProgress(to: webView)
            onReady?(true)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            reportFailure()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            reportFailure()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            reportFailure()
        }

        private func reportFailure() {
            ready = false
            onReady?(false)
        }

        private func sendProgress(to webView: WKWebView) {
            guard ready, delivered != current else { return }
            delivered = current
            if let current {
                webView.callAsyncJavaScript("""
                    window.setExportProgress(percent, phase);
                    window.setExporting(true);
                    """, arguments: ["percent": current.percent, "phase": current.phase],
                    in: nil, in: .page, completionHandler: nil)
            } else {
                webView.evaluateJavaScript("window.setExporting?.(false)")
            }
        }
    }
}
