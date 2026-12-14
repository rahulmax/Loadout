import SwiftUI
import AppKit

/// Plain text in a fixed-width font. SwiftUI's own editor follows the Mac's typing
/// settings, and one curly quote is enough to break a JSON file.
struct CodeEditor: NSViewRepresentable {
    @Binding var text: String
    let label: String
    var focusOnOpen = false

    static let font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.delegate = context.coordinator
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.usesFindBar = true
        view.font = Self.font
        view.textColor = NSColor(Theme.text)
        view.insertionPointColor = NSColor(Theme.focus)
        view.textContainerInset = NSSize(width: 8, height: 10)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.smartInsertDeleteEnabled = false
        view.setAccessibilityLabel(label)
        view.string = text
        if focusOnOpen {
            DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
        view.string = text
        view.undoManager?.removeAllActions(withTarget: view.textStorage as Any)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeEditor
        /// One per editor, so undo in one never reaches into another.
        private let undo = UndoManager()

        init(_ parent: CodeEditor) { self.parent = parent }

        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        func textDidChange(_ notification: Notification) {
            if let view = notification.object as? NSTextView { parent.text = view.string }
        }
    }
}

/// An editor with its border, and a height that fits the text up to a point.
struct CodeBox: View {
    @Binding var text: String
    let label: String
    var focusOnOpen = false
    /// Nil fills the space there is.
    var tallest: CGFloat?

    private var height: CGFloat? {
        guard let tallest else { return nil }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { $0 + 1 + $1.count / 100 }
        return min(tallest, max(90, CGFloat(lines) * 16 + 28))
    }

    var body: some View {
        CodeEditor(text: $text, label: label, focusOnOpen: focusOnOpen)
            .frame(maxWidth: .infinity, maxHeight: tallest == nil ? .infinity : nil)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.sunken))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.borderStrong, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// A whole file as text, with Save and Cancel. Used for settings and for CLAUDE.md.
struct FileEditor: View {
    @ObservedObject var store: AppStore
    let url: URL
    var problem: (String) -> String? = { _ in nil }

    private var draft: Draft? { store.draft(url) }

    var body: some View {
        let text = draft?.text ?? ""
        let wrong = problem(text)
        let changed = draft.map { $0.text != $0.original } ?? false
        VStack(spacing: 10) {
            CodeBox(
                text: Binding(get: { text }, set: { store.updateDraft($0, in: url) }),
                label: url.lastPathComponent, focusOnOpen: true
            )
            .id(url)
            HStack(spacing: 8) {
                if let wrong {
                    Icon("lucide-triangle-alert").foregroundStyle(Theme.warn)
                    Text(verbatim: wrong).foregroundStyle(Theme.text)
                } else {
                    Text(verbatim: (url.path as NSString).abbreviatingWithTildeInPath).foregroundStyle(Theme.textSecondary).textSelection(.enabled)
                }
                Spacer(minLength: 12)
                Button(changed ? "Cancel" : "Close") { store.discardDraft(url) }
                    .buttonStyle(PushButtonStyle())
                Button("Save") { store.saveDraft(url) }
                    .buttonStyle(PushButtonStyle(kind: .primary))
                    .keyboardShortcut("s")
                    .disabled(!changed || wrong != nil)
            }
            .font(.body13)
        }
    }
}
