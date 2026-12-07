import Foundation

/// 划词触发方式：在防误触与便捷性之间自由权衡。
nonisolated enum SelectionTriggerMode: String, CaseIterable, Identifiable, Sendable {
    case auto
    case optionKey
    case commandKey
    case hotkeyOnly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "自动划词"
        case .optionKey: return "按住 ⌥ Option 划词"
        case .commandKey: return "按住 ⌘ Command 划词"
        case .hotkeyOnly: return "仅快捷键触发"
        }
    }

    var detailText: String {
        switch self {
        case .auto: return "鼠标拖动或双击选中文字后立即弹出翻译浮窗。"
        case .optionKey: return "仅在按下或松开鼠标时按住 ⌥ 键才触发，避免日常复制误弹窗。"
        case .commandKey: return "仅在按下或松开鼠标时按住 ⌘ 键才触发，避免日常复制误弹窗。"
        case .hotkeyOnly: return "不自动响应鼠标划词，仅通过全局快捷键（⌃⌥T）翻译当前选中文本。"
        }
    }

    static func from(rawValue: String?) -> SelectionTriggerMode {
        guard let rawValue,
              let mode = SelectionTriggerMode(rawValue: rawValue.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return .auto
        }
        return mode
    }
}

/// 解析和序列化用户自定义忽略应用的 Bundle ID 列表（支持逗号/换行分隔）。
nonisolated enum IgnoredBundleIDsCodec {
    static func parse(_ raw: String?) -> [String] {
        guard let raw else { return [] }
        let separators = CharacterSet(charactersIn: ",;\n\r")
        var seen = Set<String>()
        var result: [String] = []
        for token in raw.components(separatedBy: separators) {
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            guard seen.insert(key).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    static func encode(_ bundleIDs: [String]) -> String? {
        let normalized = parse(bundleIDs.joined(separator: "\n"))
        return normalized.isEmpty ? nil : normalized.joined(separator: ",")
    }
}
