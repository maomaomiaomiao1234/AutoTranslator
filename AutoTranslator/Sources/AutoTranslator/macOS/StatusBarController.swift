import Cocoa

protocol StatusBarControllerDelegate: AnyObject {
    var currentBackend: String { get }
    var isMonitoringPaused: Bool { get }
    var currentTheme: Theme { get }
    var isAccessibilityGranted: Bool { get }
    var frontmostExternalApp: (bundleID: String, name: String)? { get }
    func isUserIgnoredApp(bundleID: String) -> Bool
    func statusBarRequestedManualTranslation()
    func statusBarRequestedTranslateSelection()
    func statusBarRequestedScreenshotTranslation()
    func statusBarRequestedOverlayTranslation()
    func statusBarRequestedOpenHistory()
    func statusBarRequestedSwitchBackend(to backend: String)
    func statusBarRequestedTogglePause()
    func statusBarRequestedToggleIgnoreApp(bundleID: String, name: String)
    func statusBarRequestedOpenPreferences()
    func statusBarRequestedSetTheme(_ theme: Theme)
    func statusBarRequestedOpenAccessibilitySettings()
    func statusBarRequestedQuit()
}

/// 菜单栏图标 + 下拉菜单。
final class StatusBarController: NSObject {

    weak var delegate: StatusBarControllerDelegate?

    private let statusItem: NSStatusItem
    private let menu = NSMenu()

    private let backendLLMItem = NSMenuItem(title: "大模型 (OpenAI 兼容)", action: #selector(switchToLLM), keyEquivalent: "")
    private let backendGoogleItem = NSMenuItem(title: "谷歌翻译", action: #selector(switchToGoogle), keyEquivalent: "")
    private let backendAppleItem = NSMenuItem(title: "系统翻译（离线）", action: #selector(switchToApple), keyEquivalent: "")
    private let manualInputItem = NSMenuItem(
        title: "翻译输入… (\(GlobalHotKeyManager.manualInputShortcutLabel))",
        action: #selector(startManualTranslation),
        keyEquivalent: ""
    )
    private let translateSelectionItem = NSMenuItem(
        title: "翻译选中文本 (\(GlobalHotKeyManager.translateSelectionShortcutLabel))",
        action: #selector(startTranslateSelection),
        keyEquivalent: ""
    )
    private let screenshotItem = NSMenuItem(
        title: "截图翻译 (\(GlobalHotKeyManager.screenshotShortcutLabel))",
        action: #selector(startScreenshotTranslation),
        keyEquivalent: ""
    )
    private let overlayItem = NSMenuItem(
        title: "贴图翻译 (\(GlobalHotKeyManager.overlayShortcutLabel))",
        action: #selector(startOverlayTranslation),
        keyEquivalent: ""
    )
    private let historyItem = NSMenuItem(title: "翻译历史…", action: #selector(openHistory), keyEquivalent: "")
    private let pauseItem = NSMenuItem(
        title: "暂停监听 (\(GlobalHotKeyManager.monitoringShortcutLabel))",
        action: #selector(togglePause),
        keyEquivalent: ""
    )
    private let ignoreAppItem = NSMenuItem(
        title: "在当前应用中暂停划词",
        action: #selector(toggleIgnoreCurrentApp),
        keyEquivalent: ""
    )
    private var currentExternalAppTarget: (bundleID: String, name: String)?
    private let prefsItem = NSMenuItem(title: "偏好设置…", action: #selector(openPreferences), keyEquivalent: ",")
    private let quitItem = NSMenuItem(title: "退出 AutoTranslator", action: #selector(quitApp), keyEquivalent: "q")
    private let statusItemMenuItem = NSMenuItem(title: "AutoTranslator", action: nil, keyEquivalent: "")
    private let accessibilityItem = NSMenuItem(
        title: "打开辅助功能设置…",
        action: #selector(openAccessibilitySettings),
        keyEquivalent: ""
    )

    // 主题子菜单
    private let themeMenuItem = NSMenuItem(title: "主题外观", action: nil, keyEquivalent: "")
    private let themeSubmenu = NSMenu()
    private var themeItems: [Theme: NSMenuItem] = [:]

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        configureButton()
        buildMenu()
    }

    private func configureButton() {
        if let button = statusItem.button {
            // SF Symbol：翻译图标；老版本系统回退到文本。
            if #available(macOS 11.0, *),
               let image = NSImage(systemSymbolName: "character.bubble", accessibilityDescription: "AutoTranslator") {
                image.isTemplate = true
                button.image = image
            } else {
                button.title = "译"
            }
            button.toolTip = "AutoTranslator"
        }
    }

    private func buildMenu() {
        // 手动管理 isEnabled（如未授权时禁用「暂停监听」），需关闭 AppKit 的自动启用。
        menu.autoenablesItems = false
        statusItemMenuItem.isEnabled = false
        menu.addItem(statusItemMenuItem)
        // 仅在辅助功能未授权时显示（见 refresh()），提供直达系统设置的入口。
        accessibilityItem.target = self
        accessibilityItem.isHidden = true
        menu.addItem(accessibilityItem)
        menu.addItem(.separator())

        let backendHeader = NSMenuItem(title: "翻译后端", action: nil, keyEquivalent: "")
        backendHeader.isEnabled = false
        menu.addItem(backendHeader)

        backendLLMItem.target = self
        backendGoogleItem.target = self
        backendAppleItem.target = self
        menu.addItem(backendLLMItem)
        menu.addItem(backendGoogleItem)
        if TranslationBackend.isAppleAvailable {
            menu.addItem(backendAppleItem)
        }
        menu.addItem(.separator())

        manualInputItem.target = self
        menu.addItem(manualInputItem)

        translateSelectionItem.target = self
        menu.addItem(translateSelectionItem)

        screenshotItem.target = self
        menu.addItem(screenshotItem)

        overlayItem.target = self
        menu.addItem(overlayItem)

        historyItem.target = self
        menu.addItem(historyItem)

        pauseItem.target = self
        menu.addItem(pauseItem)

        ignoreAppItem.target = self
        ignoreAppItem.isHidden = true
        menu.addItem(ignoreAppItem)
        menu.addItem(.separator())

        // 主题外观子菜单
        for theme in Theme.allCases {
            let item = NSMenuItem(
                title: theme.displayName,
                action: #selector(selectTheme(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = theme.rawValue
            if #available(macOS 11.0, *) {
                switch theme {
                case .system:
                    item.image = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: nil)
                case .light:
                    item.image = NSImage(systemSymbolName: "sun.max", accessibilityDescription: nil)
                case .dark:
                    item.image = NSImage(systemSymbolName: "moon", accessibilityDescription: nil)
                }
            }
            themeSubmenu.addItem(item)
            themeItems[theme] = item
        }
        themeMenuItem.submenu = themeSubmenu
        menu.addItem(themeMenuItem)
        menu.addItem(.separator())

        prefsItem.target = self
        menu.addItem(prefsItem)
        menu.addItem(.separator())

        quitItem.target = self
        menu.addItem(quitItem)

        if #available(macOS 11.0, *) {
            accessibilityItem.image = NSImage(systemSymbolName: "hand.raised", accessibilityDescription: nil)
            backendLLMItem.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
            backendGoogleItem.image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
            backendAppleItem.image = NSImage(systemSymbolName: "apple.logo", accessibilityDescription: nil)
            manualInputItem.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: nil)
            translateSelectionItem.image = NSImage(systemSymbolName: "character.cursor.ibeam", accessibilityDescription: nil)
            screenshotItem.image = NSImage(systemSymbolName: "text.viewfinder", accessibilityDescription: nil)
            overlayItem.image = NSImage(systemSymbolName: "photo.on.rectangle.angled", accessibilityDescription: nil)
            historyItem.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)
            pauseItem.image = NSImage(systemSymbolName: "pause.circle", accessibilityDescription: nil)
            ignoreAppItem.image = NSImage(systemSymbolName: "nosign", accessibilityDescription: nil)
            themeMenuItem.image = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: nil)
            prefsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
            quitItem.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        }

        menu.delegate = self
        statusItem.menu = menu
    }

    /// 由外部在状态变更后调用以刷新勾选/标题。
    func refresh() {
        guard let delegate = delegate else { return }
        let backend = delegate.currentBackend
        backendLLMItem.state = backend == "llm" ? .on : .off
        backendGoogleItem.state = backend == "google" ? .on : .off
        backendAppleItem.state = backend == "apple" ? .on : .off

        let currentTheme = delegate.currentTheme
        for (theme, item) in themeItems {
            item.state = theme == currentTheme ? .on : .off
        }
        themeMenuItem.title = "主题外观（\(currentTheme.displayName)）"

        let paused = delegate.isMonitoringPaused
        pauseItem.title = paused
            ? "恢复监听 (\(GlobalHotKeyManager.monitoringShortcutLabel))"
            : "暂停监听 (\(GlobalHotKeyManager.monitoringShortcutLabel))"
        if #available(macOS 11.0, *) {
            pauseItem.image = NSImage(
                systemSymbolName: paused ? "play.circle" : "pause.circle",
                accessibilityDescription: nil
            )
        }

        let accessibilityGranted = delegate.isAccessibilityGranted
        accessibilityItem.isHidden = accessibilityGranted
        pauseItem.isEnabled = accessibilityGranted
        translateSelectionItem.isEnabled = accessibilityGranted
        if accessibilityGranted, let targetApp = delegate.frontmostExternalApp {
            currentExternalAppTarget = targetApp
            let ignored = delegate.isUserIgnoredApp(bundleID: targetApp.bundleID)
            ignoreAppItem.isHidden = false
            ignoreAppItem.isEnabled = true
            ignoreAppItem.state = ignored ? .on : .off
            ignoreAppItem.title = ignored
                ? "在「\(targetApp.name)」中恢复划词"
                : "在「\(targetApp.name)」中暂停划词"
        } else {
            currentExternalAppTarget = nil
            ignoreAppItem.isHidden = true
        }
        if !accessibilityGranted {
            statusItemMenuItem.title = "AutoTranslator · 等待辅助功能授权"
        } else {
            statusItemMenuItem.title = paused
                ? "AutoTranslator · 已暂停"
                : "AutoTranslator · \(TranslationBackend.shortName(backend))"
        }

        if let button = statusItem.button {
            button.appearsDisabled = paused || !accessibilityGranted
        }
    }

    // MARK: - Actions

    @objc private func switchToLLM() {
        delegate?.statusBarRequestedSwitchBackend(to: "llm")
    }

    @objc private func switchToGoogle() {
        delegate?.statusBarRequestedSwitchBackend(to: "google")
    }

    @objc private func switchToApple() {
        delegate?.statusBarRequestedSwitchBackend(to: "apple")
    }

    @objc private func togglePause() {
        delegate?.statusBarRequestedTogglePause()
    }

    @objc private func startManualTranslation() {
        delegate?.statusBarRequestedManualTranslation()
    }

    @objc private func startTranslateSelection() {
        delegate?.statusBarRequestedTranslateSelection()
    }

    @objc private func toggleIgnoreCurrentApp() {
        guard let target = currentExternalAppTarget else { return }
        delegate?.statusBarRequestedToggleIgnoreApp(bundleID: target.bundleID, name: target.name)
    }

    @objc private func startScreenshotTranslation() {
        delegate?.statusBarRequestedScreenshotTranslation()
    }

    @objc private func startOverlayTranslation() {
        delegate?.statusBarRequestedOverlayTranslation()
    }

    @objc private func openHistory() {
        delegate?.statusBarRequestedOpenHistory()
    }

    @objc private func openPreferences() {
        delegate?.statusBarRequestedOpenPreferences()
    }

    @objc private func selectTheme(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let theme = Theme(rawValue: raw) else { return }
        delegate?.statusBarRequestedSetTheme(theme)
    }

    @objc private func openAccessibilitySettings() {
        delegate?.statusBarRequestedOpenAccessibilitySettings()
    }

    @objc private func quitApp() {
        delegate?.statusBarRequestedQuit()
    }
}

extension StatusBarController: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        refresh()
    }
}
