import Cocoa
import SwiftUI

protocol PreferencesWindowControllerDelegate: AnyObject {
    func preferencesDidSave(
        backend: String,
        apiKey: String?,
        srcLang: String,
        destLang: String,
        theme: Theme,
        floatingWindowMode: FloatingWindowMode,
        globalHotKeysEnabled: Bool
    )
    func preferencesCurrentSourceLang() -> String
    func preferencesCurrentDestLang() -> String
    func preferencesCurrentTheme() -> Theme
    func preferencesCurrentFloatingWindowMode() -> FloatingWindowMode
    func preferencesCurrentTriggerMode() -> SelectionTriggerMode
    func preferencesCurrentIgnoredBundleIDs() -> [String]
}

final class PreferencesWindowController: NSWindowController {

    weak var prefDelegate: PreferencesWindowControllerDelegate?

    private let hostingView: NSHostingView<PreferencesView>
    private var isRootViewLoaded = false

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 680),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "偏好设置"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 640, height: 620)
        window.setFrameAutosaveName("AutoTranslatorPreferencesWindow")
        window.center()

        hostingView = NSHostingView(rootView: PreferencesWindowController.makeView(
            snapshot: PreferencesWindowController.makeSnapshot(prefDelegate: nil),
            onSave: { _ in },
            onClose: {}
        ))

        super.init(window: window)
        window.contentView = hostingView
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func showWindow(_ sender: Any?) {
        reloadRootViewIfNeeded()
        super.showWindow(sender)
    }

    func showAndFocus() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func reloadRootViewIfNeeded() {
        guard window?.isVisible != true || !isRootViewLoaded else { return }
        reloadRootView()
    }

    private func reloadRootView() {
        hostingView.rootView = Self.makeView(
            snapshot: Self.makeSnapshot(prefDelegate: prefDelegate),
            onSave: { [weak self] payload in
                self?.save(payload)
            },
            onClose: { [weak self] in
                self?.window?.performClose(nil)
            }
        )
        isRootViewLoaded = true
    }

    private static func makeSnapshot(prefDelegate: PreferencesWindowControllerDelegate?) -> PreferencesSnapshot {
        let backend = ConfigStore.shared.resolvedValue(for: .backend) ?? "llm"
        let apiKey = ConfigStore.shared.resolvedValue(for: .llmKey)
            ?? ConfigStore.shared.resolvedValue(for: .deepseekKey)
            ?? ConfigStore.shared.resolvedValue(for: .dashscopeKey)
            ?? ""
        let model = ConfigStore.shared.resolvedValue(for: .llmModel) ?? ""
        let baseURL = ConfigStore.shared.resolvedValue(for: .llmBaseURL) ?? ""
        let ttsApiKey = ConfigStore.shared.resolvedValue(for: .ttsKey) ?? ""
        let ttsAutoPlay = Self.boolValue(ConfigStore.shared.resolvedValue(for: .ttsAutoPlay))
        let ttsSystemFallback = Self.boolValue(
            ConfigStore.shared.resolvedValue(for: .ttsSystemFallback),
            defaultValue: true
        )
        let rawTTSVoice = SpeechService.normalizedStoredVoice(ConfigStore.shared.resolvedValue(for: .ttsVoice))
        let ttsVoice = rawTTSVoice.isEmpty ? SpeechService.defaultVoice : rawTTSVoice
        let ttsBaseURL = SpeechService.normalizedStoredEndpoint(ConfigStore.shared.resolvedValue(for: .ttsBaseURL))
        let source = prefDelegate?.preferencesCurrentSourceLang()
            ?? ConfigStore.shared.resolvedValue(for: .srcLang)
            ?? Languages.defaultSourceCode
        let target = prefDelegate?.preferencesCurrentDestLang()
            ?? ConfigStore.shared.resolvedValue(for: .destLang)
            ?? Languages.defaultTargetCode
        let theme = prefDelegate?.preferencesCurrentTheme()
            ?? Theme.from(rawValue: ConfigStore.shared.resolvedValue(for: .theme))
        let floatingWindowMode = prefDelegate?.preferencesCurrentFloatingWindowMode()
            ?? FloatingWindowMode.from(rawValue: ConfigStore.shared.resolvedValue(for: .floatingWindowMode))
        let clipboardFallback = Self.boolValue(
            ConfigStore.shared.resolvedValue(for: .clipboardFallback),
            defaultValue: true
        )
        let triggerMode = prefDelegate?.preferencesCurrentTriggerMode()
            ?? SelectionTriggerMode.from(rawValue: ConfigStore.shared.resolvedValue(for: .selectionTriggerMode))
        let ignoredBundleIDs = prefDelegate?.preferencesCurrentIgnoredBundleIDs()
            ?? IgnoredBundleIDsCodec.parse(ConfigStore.shared.resolvedValue(for: .ignoredBundleIDs))
        let globalHotKeysEnabled = Self.boolValue(
            ConfigStore.shared.resolvedValue(for: .globalHotKeysEnabled),
            defaultValue: true
        )
        let historyAutoSave = Self.boolValue(
            ConfigStore.shared.resolvedValue(for: .historyAutoSave),
            defaultValue: true
        )

        return PreferencesSnapshot(
            backend: TranslationBackend.isValid(backend) ? backend : "llm",
            apiKey: apiKey,
            model: model,
            baseURL: baseURL,
            ttsApiKey: ttsApiKey,
            ttsAutoPlay: ttsAutoPlay,
            ttsSystemFallback: ttsSystemFallback,
            ttsVoice: ttsVoice,
            ttsBaseURL: ttsBaseURL,
            sourceLang: Languages.nameByCode[source] == nil ? Languages.defaultSourceCode : source,
            targetLang: (target == "auto" || Languages.nameByCode[target] == nil) ? Languages.defaultTargetCode : target,
            theme: theme,
            floatingWindowMode: floatingWindowMode,
            clipboardFallback: clipboardFallback,
            selectionTriggerMode: triggerMode,
            ignoredBundleIDsText: ignoredBundleIDs.joined(separator: "\n"),
            globalHotKeysEnabled: globalHotKeysEnabled,
            historyAutoSave: historyAutoSave,
            launchAtLogin: LaunchAtLoginManager.isEnabled
        )
    }

    private static func boolValue(_ value: String?, defaultValue: Bool = false) -> Bool {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !value.isEmpty else {
            return defaultValue
        }
        if defaultValue {
            return !["0", "false", "no", "off"].contains(value)
        }
        return ["1", "true", "yes", "on"].contains(value)
    }

    private static func makeView(
        snapshot: PreferencesSnapshot,
        onSave: @escaping (PreferencesSavePayload) -> Void,
        onClose: @escaping () -> Void
    ) -> PreferencesView {
        PreferencesView(
            snapshot: snapshot,
            configPath: ConfigStore.shared.configFileURL.path,
            onSave: onSave,
            onClose: onClose
        )
    }

    private func save(_ payload: PreferencesSavePayload) {
        let ignoredEncoded = IgnoredBundleIDsCodec.encode(
            IgnoredBundleIDsCodec.parse(payload.ignoredBundleIDsText)
        )
        var updates: [ConfigStore.Key: String?] = [
            .backend: payload.backend,
            .srcLang: payload.sourceLang,
            .destLang: payload.targetLang,
            .theme: payload.theme.rawValue,
            .llmModel: payload.model,
            .llmBaseURL: payload.baseURL,
            .ttsKey: payload.ttsApiKey,
            .ttsAutoPlay: payload.ttsAutoPlay ? "true" : nil,
            .ttsSystemFallback: payload.ttsSystemFallback ? nil : "false",
            .ttsModel: nil,
            .ttsVoice: payload.ttsVoice,
            .ttsBaseURL: payload.ttsBaseURL,
            .floatingWindowMode: payload.floatingWindowMode.rawValue,
            .clipboardFallback: payload.clipboardFallback ? nil : "false",
            .selectionTriggerMode: payload.selectionTriggerMode == .auto ? nil : payload.selectionTriggerMode.rawValue,
            .ignoredBundleIDs: ignoredEncoded,
            .globalHotKeysEnabled: payload.globalHotKeysEnabled ? nil : "false",
            .historyAutoSave: payload.historyAutoSave ? nil : "false",
        ]

        // 统一写入通用槽位 LLM_API_KEY，不再把同一把 Key 同时塞进三个槽位互相覆盖；
        // 仅在用户主动清空时一并清理旧槽位，避免清空后回读出遗留 Key。
        if let apiKey = payload.apiKey {
            updates[.llmKey] = apiKey
        } else {
            updates[.llmKey] = nil
            updates[.deepseekKey] = nil
            updates[.dashscopeKey] = nil
        }

        ConfigStore.shared.update(updates)
        TranslationHistoryStore.shared.setAutoSaveEnabled(payload.historyAutoSave)
        if LaunchAtLoginManager.isAvailable, payload.launchAtLogin != LaunchAtLoginManager.isEnabled {
            do {
                try LaunchAtLoginManager.setEnabled(payload.launchAtLogin)
            } catch {
                AppLog.error("更新开机自启状态失败: \(error.localizedDescription)")
            }
        }
        prefDelegate?.preferencesDidSave(
            backend: payload.backend,
            apiKey: payload.apiKey,
            srcLang: payload.sourceLang,
            destLang: payload.targetLang,
            theme: payload.theme,
            floatingWindowMode: payload.floatingWindowMode,
            globalHotKeysEnabled: payload.globalHotKeysEnabled
        )
        isRootViewLoaded = false
    }
}
