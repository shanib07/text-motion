import SwiftUI
import UIKit

struct HTMLSource {
    static let editorLimit = 16_384
    let text: String
    let byteCount: Int

    init(_ text: String = "") {
        self.text = text
        byteCount = text.utf8.count
    }

    var isLarge: Bool { byteCount > Self.editorLimit }
    var isEmpty: Bool { !isLarge && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

struct HTMLSourceEditor: UIViewRepresentable {
    let text: String
    @Binding var editing: Bool
    let onChange: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        view.autocapitalizationType = .none
        view.autocorrectionType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.accessibilityLabel = "Pasted HTML source"
        view.accessibilityIdentifier = "Pasted HTML source"
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.editor = self
        if view.text != text { view.text = text }
        if view.isFirstResponder && !editing { view.resignFirstResponder() }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var editor: HTMLSourceEditor

        init(_ editor: HTMLSourceEditor) { self.editor = editor }

        func textViewDidBeginEditing(_ textView: UITextView) { editor.editing = true }

        func textViewDidEndEditing(_ textView: UITextView) {
            if editor.editing { editor.editing = false }
        }

        func textViewDidChange(_ textView: UITextView) { editor.onChange(textView.text) }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText replacement: String) -> Bool {
            let current = textView.text ?? ""
            guard current.utf8.count + replacement.utf8.count > HTMLSource.editorLimit,
                  let selection = Range(range, in: current) else { return true }
            let updated = current.replacingCharacters(in: selection, with: replacement)
            guard updated.utf8.count > HTMLSource.editorLimit else { return true }
            editor.onChange(updated)
            return false
        }
    }
}
