import AppKit
import SwiftUI

final class HistoryWindowController: NSWindowController, NSWindowDelegate {
    private let hostingView: NSHostingView<TranslationHistoryView>
    private let store: TranslationHistoryStore

    init(store: TranslationHistoryStore,
         onSpeakText: @escaping (_ text: String, _ languageHint: String) -> Void = { _, _ in },
         onOpenInFloatingWindow: @escaping (_ sourceText: String) -> Void = { _ in }) {
        self.store = store
        let rootView = TranslationHistoryView(
            store: store,
            onSpeakText: onSpeakText,
            onOpenInFloatingWindow: onOpenInFloatingWindow
        )
        hostingView = NSHostingView(rootView: rootView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "翻译历史"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 760, height: 500)
        window.setFrameAutosaveName("AutoTranslatorHistoryWindow")
        window.contentView = hostingView
        window.center()

        super.init(window: window)
        window.delegate = self
        store.deactivatePageLoading()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func showAndFocus() {
        store.activatePageLoading()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        store.deactivatePageLoading()
    }
}
