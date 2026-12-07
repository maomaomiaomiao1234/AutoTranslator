import Carbon
import Foundation

final class GlobalHotKeyManager {
    enum Command: UInt32, CaseIterable {
        case toggleMonitoring = 1
        case translateSelection = 2
        case manualInput = 3
        case screenshotTranslation = 4
        case overlayTranslation = 5

        var keyCode: UInt32 {
            switch self {
            case .toggleMonitoring: return UInt32(kVK_ANSI_E)
            case .translateSelection: return UInt32(kVK_ANSI_T)
            case .manualInput: return UInt32(kVK_ANSI_I)
            case .screenshotTranslation: return UInt32(kVK_ANSI_S)
            case .overlayTranslation: return UInt32(kVK_ANSI_O)
            }
        }

        var shortcutLabel: String {
            switch self {
            case .toggleMonitoring: return GlobalHotKeyManager.monitoringShortcutLabel
            case .translateSelection: return GlobalHotKeyManager.translateSelectionShortcutLabel
            case .manualInput: return GlobalHotKeyManager.manualInputShortcutLabel
            case .screenshotTranslation: return GlobalHotKeyManager.screenshotShortcutLabel
            case .overlayTranslation: return GlobalHotKeyManager.overlayShortcutLabel
            }
        }
    }

    // 统一使用 ⌃⌥ 组合：避免裸 ⌥+字母 拦截系统重音符死键（如 ⌥E → é）。
    static let monitoringShortcutLabel = "⌃⌥E"
    static let translateSelectionShortcutLabel = "⌃⌥T"
    static let manualInputShortcutLabel = "⌃⌥I"
    static let screenshotShortcutLabel = "⌃⌥S"
    static let overlayShortcutLabel = "⌃⌥O"

    var onToggleMonitoring: (() -> Void)?
    var onTranslateSelection: (() -> Void)?
    var onManualInput: (() -> Void)?
    var onScreenshotTranslation: (() -> Void)?
    var onOverlayTranslation: (() -> Void)?

    /// 注册失败（例如被其他应用占用）的快捷键标签列表，可供诊断或通知展示。
    private(set) var failedShortcuts: [String] = []
    private(set) var isStarted = false

    private var eventHandler: EventHandlerRef?
    private var hotKeys: [EventHotKeyRef] = []
    private let signature = GlobalHotKeyManager.fourCharCode("ATKH")

    deinit {
        stop()
    }

    func start() {
        guard eventHandler == nil else { return }
        failedShortcuts = []

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            Self.hotKeyEventHandler,
            1,
            &eventType,
            userData,
            &eventHandler
        )

        guard installStatus == noErr else {
            AppLog.error("注册全局快捷键处理器失败: \(installStatus)")
            eventHandler = nil
            failedShortcuts = Command.allCases.map(\.shortcutLabel)
            return
        }

        isStarted = true
        for command in Command.allCases {
            register(
                command: command,
                keyCode: command.keyCode,
                shortcutLabel: command.shortcutLabel
            )
        }
    }

    func restart() {
        stop()
        start()
    }

    func stop() {
        for hotKey in hotKeys {
            UnregisterEventHotKey(hotKey)
        }
        hotKeys.removeAll()
        failedShortcuts = []
        isStarted = false

        if let eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
    }

    private func register(command: Command, keyCode: UInt32, shortcutLabel: String) {
        let hotKeyID = EventHotKeyID(signature: signature, id: command.rawValue)
        var hotKeyRef: EventHotKeyRef?
        let modifiers = UInt32(controlKey | optionKey)
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        guard status == noErr, let hotKeyRef else {
            AppLog.error("注册全局快捷键 \(shortcutLabel) 失败: \(status)")
            failedShortcuts.append(shortcutLabel)
            return
        }

        hotKeys.append(hotKeyRef)
    }

    private func handle(commandID: UInt32) {
        guard let command = Command(rawValue: commandID) else { return }
        switch command {
        case .toggleMonitoring:
            onToggleMonitoring?()
        case .translateSelection:
            onTranslateSelection?()
        case .manualInput:
            onManualInput?()
        case .screenshotTranslation:
            onScreenshotTranslation?()
        case .overlayTranslation:
            onOverlayTranslation?()
        }
    }

    private static let hotKeyEventHandler: EventHandlerUPP = { _, eventRef, userData in
        guard let eventRef, let userData else { return noErr }

        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            eventRef,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )

        guard status == noErr else { return status }

        let manager = Unmanaged<GlobalHotKeyManager>
            .fromOpaque(userData)
            .takeUnretainedValue()
        manager.handle(commandID: hotKeyID.id)
        return noErr
    }

    private static func fourCharCode(_ string: String) -> OSType {
        string.utf8.reduce(0) { result, character in
            (result << 8) + OSType(character)
        }
    }
}
