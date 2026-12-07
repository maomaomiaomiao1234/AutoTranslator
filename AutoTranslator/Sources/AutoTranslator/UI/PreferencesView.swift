import AppKit
import SwiftUI

struct PreferencesSnapshot {
    var backend: String
    var apiKey: String
    var model: String
    var baseURL: String
    var ttsApiKey: String
    var ttsAutoPlay: Bool
    var ttsSystemFallback: Bool
    var ttsVoice: String
    var ttsBaseURL: String
    var sourceLang: String
    var targetLang: String
    var theme: Theme
    var floatingWindowMode: FloatingWindowMode
    var clipboardFallback: Bool
    var selectionTriggerMode: SelectionTriggerMode
    var ignoredBundleIDsText: String
    var globalHotKeysEnabled: Bool
    var historyAutoSave: Bool
    var launchAtLogin: Bool
}

struct PreferencesSavePayload {
    let backend: String
    let apiKey: String?
    let model: String?
    let baseURL: String?
    let ttsApiKey: String?
    let ttsAutoPlay: Bool
    let ttsSystemFallback: Bool
    let ttsVoice: String?
    let ttsBaseURL: String?
    let sourceLang: String
    let targetLang: String
    let theme: Theme
    let floatingWindowMode: FloatingWindowMode
    let clipboardFallback: Bool
    let selectionTriggerMode: SelectionTriggerMode
    let ignoredBundleIDsText: String
    let globalHotKeysEnabled: Bool
    let historyAutoSave: Bool
    let launchAtLogin: Bool
}

private struct LLMProviderPreset: Identifiable {
    let id: String
    let name: String
    let baseURL: String
    let model: String

    static let all: [LLMProviderPreset] = [
        LLMProviderPreset(
            id: "dashscope",
            name: "DashScope",
            baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",
            model: "deepseek-v4-flash"
        ),
        LLMProviderPreset(
            id: "deepseek",
            name: "DeepSeek 官方",
            baseURL: "https://api.deepseek.com/v1",
            model: "deepseek-chat"
        ),
        LLMProviderPreset(
            id: "openrouter",
            name: "OpenRouter",
            baseURL: "https://openrouter.ai/api/v1",
            model: "deepseek/deepseek-chat"
        ),
        LLMProviderPreset(
            id: "openai",
            name: "OpenAI",
            baseURL: "https://api.openai.com/v1",
            model: "gpt-4o-mini"
        ),
        LLMProviderPreset(
            id: "ollama",
            name: "Ollama 本地",
            baseURL: "http://localhost:11434/v1",
            model: "qwen2.5:7b"
        ),
    ]
}

private enum PreferencesPane: String, CaseIterable, Identifiable {
    case translation
    case selection
    case speech
    case appearance

    var id: String { rawValue }

    var title: String {
        switch self {
        case .translation: return "翻译"
        case .selection: return "取词与快捷键"
        case .speech: return "语音"
        case .appearance: return "语言与通用"
        }
    }

    var icon: String {
        switch self {
        case .translation: return "bolt.horizontal"
        case .selection: return "text.viewfinder"
        case .speech: return "speaker.wave.2"
        case .appearance: return "paintpalette"
        }
    }
}

private enum PreferenceMetrics {
    static let controlWidth: CGFloat = 292
    static let controlHeight: CGFloat = 36
}

struct PreferencesView: View {
    @State private var backend: String
    @State private var apiKey: String
    @State private var model: String
    @State private var baseURL: String
    @State private var ttsApiKey: String
    @State private var ttsAutoPlay: Bool
    @State private var ttsSystemFallback: Bool
    @State private var ttsVoice: String
    @State private var ttsBaseURL: String
    @State private var sourceLang: String
    @State private var targetLang: String
    @State private var theme: Theme
    @State private var floatingWindowMode: FloatingWindowMode
    @State private var clipboardFallback: Bool
    @State private var selectionTriggerMode: SelectionTriggerMode
    @State private var ignoredBundleIDsText: String
    @State private var globalHotKeysEnabled: Bool
    @State private var historyAutoSave: Bool
    @State private var launchAtLogin: Bool

    @State private var statusText = ""
    @State private var selectedPane: PreferencesPane = .translation
    @State private var showAPIKey = false
    @State private var showTTSAPIKey = false
    @State private var isTestingConnection = false
    @State private var connectionTestMessage: String?
    @State private var connectionTestSucceeded = false

    let configPath: String
    let onSave: (PreferencesSavePayload) -> Void
    let onClose: () -> Void

    init(snapshot: PreferencesSnapshot,
         configPath: String,
         onSave: @escaping (PreferencesSavePayload) -> Void,
         onClose: @escaping () -> Void) {
        _backend = State(initialValue: snapshot.backend)
        _apiKey = State(initialValue: snapshot.apiKey)
        _model = State(initialValue: snapshot.model)
        _baseURL = State(initialValue: snapshot.baseURL)
        _ttsApiKey = State(initialValue: snapshot.ttsApiKey)
        _ttsAutoPlay = State(initialValue: snapshot.ttsAutoPlay)
        _ttsSystemFallback = State(initialValue: snapshot.ttsSystemFallback)
        _ttsVoice = State(initialValue: snapshot.ttsVoice.isEmpty ? SpeechService.defaultVoice : snapshot.ttsVoice)
        _ttsBaseURL = State(initialValue: snapshot.ttsBaseURL)
        _sourceLang = State(initialValue: snapshot.sourceLang)
        _targetLang = State(initialValue: snapshot.targetLang)
        _theme = State(initialValue: snapshot.theme)
        _floatingWindowMode = State(initialValue: snapshot.floatingWindowMode)
        _clipboardFallback = State(initialValue: snapshot.clipboardFallback)
        _selectionTriggerMode = State(initialValue: snapshot.selectionTriggerMode)
        _ignoredBundleIDsText = State(initialValue: snapshot.ignoredBundleIDsText)
        _globalHotKeysEnabled = State(initialValue: snapshot.globalHotKeysEnabled)
        _historyAutoSave = State(initialValue: snapshot.historyAutoSave)
        _launchAtLogin = State(initialValue: snapshot.launchAtLogin)
        self.configPath = configPath
        self.onSave = onSave
        self.onClose = onClose
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: AppUI.Space.l) {
                header
                paneSelector
            }
            .padding(.top, AppUI.Space.xxl)
            .padding(.horizontal, AppUI.Space.xxl)
            .padding(.bottom, AppUI.Space.l)
            .background(AppUI.panelTop)

            Rectangle()
                .fill(AppUI.cardBorder)
                .frame(height: 1)

            ScrollView {
                paneContent
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.horizontal, AppUI.Space.xxl)
                    .padding(.vertical, AppUI.Space.l)
            }
            .id(selectedPane)
            .frame(maxHeight: .infinity)

            footer
        }
        .frame(minWidth: 640, minHeight: 620)
        .background(AppUI.panelBottom)
        .tint(AppUI.accent)
    }

    private var header: some View {
        HStack(spacing: AppUI.Space.l) {
            SymbolBadge(
                symbol: "slider.horizontal.3",
                tint: AppUI.accent,
                background: AppUI.activeToolbar,
                size: 44
            )
            VStack(alignment: .leading, spacing: AppUI.Space.xs) {
                Text("偏好设置")
                    .font(.system(size: AppUI.FontSize.display, weight: .bold))
                    .foregroundStyle(AppUI.textPrimary)
                Text("配置翻译后端、划词防误触、语音朗读与通用选项。")
                    .font(.system(size: AppUI.FontSize.base))
                    .foregroundStyle(AppUI.textSecondary)
            }
            Spacer()
        }
    }

    private var paneSelector: some View {
        HStack(spacing: AppUI.Space.xs) {
            ForEach(PreferencesPane.allCases) { pane in
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        selectedPane = pane
                    }
                } label: {
                    HStack(spacing: AppUI.Space.s) {
                        Image(systemName: pane.icon)
                            .font(.system(size: AppUI.FontSize.base, weight: .semibold))
                        Text(pane.title)
                            .font(.system(size: AppUI.FontSize.base, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(selectedPane == pane ? AppUI.accent : AppUI.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                    .background {
                        if selectedPane == pane {
                            RoundedRectangle(cornerRadius: AppUI.controlRadius - 2, style: .continuous)
                                .fill(AppUI.activeToolbar)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if selectedPane == pane {
                            Capsule()
                                .fill(AppUI.accent)
                                .frame(width: 24, height: 2)
                                .padding(.bottom, AppUI.Space.xs)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selectedPane == pane ? .isSelected : [])
                .help(pane.title)
            }
        }
        .padding(AppUI.Space.xs)
        .appSurface(background: AppUI.surfaceSoft, radius: AppUI.controlRadius, border: AppUI.buttonBorder)
        .animation(.easeInOut(duration: 0.18), value: selectedPane)
    }

    @ViewBuilder
    private var paneContent: some View {
        switch selectedPane {
        case .translation:
            engineSection
        case .selection:
            selectionSection
        case .speech:
            speechSection
        case .appearance:
            languageSection
        }
    }

    private var isLLMBackend: Bool {
        backend == TranslationBackend.llm
    }

    private var engineSection: some View {
        VStack(spacing: AppUI.Space.l) {
            SettingsSection(title: "翻译 API", subtitle: "控制划词翻译、词典解释和流式输出所使用的服务。") {
                SettingRow(icon: "cpu", title: "后端", detail: "选择划词后实际使用的翻译服务。") {
                    Picker("", selection: $backend) {
                        Text("大模型 (OpenAI 兼容)").tag(TranslationBackend.llm)
                        Text("谷歌翻译").tag(TranslationBackend.google)
                        if TranslationBackend.isAppleAvailable {
                            Text("系统翻译（离线）").tag(TranslationBackend.apple)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.large)
                    .frame(width: PreferenceMetrics.controlWidth, alignment: .trailing)
                }

                SettingDivider()

                VStack(spacing: AppUI.Space.m) {
                    SettingRow(icon: "sparkles", title: "快速预设", detail: "一键填入常用服务商的 Base URL 与推荐模型。") {
                        Menu {
                            ForEach(LLMProviderPreset.all) { preset in
                                Button {
                                    baseURL = preset.baseURL
                                    model = preset.model
                                    connectionTestMessage = nil
                                } label: {
                                    Text("\(preset.name)（\(preset.model)）")
                                }
                            }
                        } label: {
                            HStack {
                                Text("选择服务商模板…")
                                    .font(.system(size: AppUI.FontSize.base))
                                    .foregroundStyle(AppUI.textPrimary)
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(AppUI.textMuted)
                            }
                            .padding(.horizontal, AppUI.Space.m)
                            .frame(width: PreferenceMetrics.controlWidth, height: PreferenceMetrics.controlHeight)
                            .appSurface(
                                background: AppUI.surfaceSoft,
                                radius: AppUI.controlRadius,
                                border: AppUI.buttonBorder
                            )
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                    }

                    SettingDivider()

                    SettingRow(
                        icon: "key",
                        title: "翻译 API Key",
                        detail: "仅大模型后端需要；留空时 macOS 15+ 会使用本机系统翻译，更早系统将提示配置。"
                    ) {
                        secretField(
                            placeholder: "sk-... (兼容 OpenAI 接口)",
                            text: $apiKey,
                            isRevealed: $showAPIKey
                        )
                    }

                    SettingDivider()

                    SettingRow(icon: "cube", title: "翻译模型", detail: "留空使用默认模型（\(LLMTranslator.defaultModel)）。") {
                        TextField(LLMTranslator.defaultModel, text: $model)
                            .preferenceTextField()
                    }

                    SettingDivider()

                    SettingRow(icon: "link", title: "翻译 Base URL", detail: "填到 /v1 即可，代码会自动拼接 /chat/completions。") {
                        TextField(LLMTranslator.defaultBaseURL, text: $baseURL)
                            .preferenceTextField()
                    }

                    SettingDivider()

                    HStack(spacing: AppUI.Space.m) {
                        if let message = connectionTestMessage {
                            Label(
                                message,
                                systemImage: connectionTestSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                            )
                            .font(.system(size: AppUI.FontSize.small, weight: .medium))
                            .foregroundStyle(connectionTestSucceeded ? AppUI.teal : AppUI.accent)
                            .lineLimit(2)
                        } else {
                            Text("填写 Key、模型和地址后可随时测试连通性。")
                                .font(.system(size: AppUI.FontSize.small))
                                .foregroundStyle(AppUI.textMuted)
                        }
                        Spacer()
                        Button {
                            runConnectionTest()
                        } label: {
                            if isTestingConnection {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.small)
                                    Text("测试中…")
                                }
                            } else {
                                Text("测试连接")
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(isTestingConnection || apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .disabled(!isLLMBackend)
                .opacity(isLLMBackend ? 1.0 : 0.45)
            }
        }
    }

    private var selectionSection: some View {
        VStack(spacing: AppUI.Space.l) {
            SettingsSection(title: "取词与防误触", subtitle: "控制划词触发条件以及如何读取其他应用中的选中文本。") {
                SettingRow(
                    icon: "hand.point.up.left",
                    title: "划词触发方式",
                    detail: selectionTriggerMode.detailText
                ) {
                    Picker("", selection: $selectionTriggerMode) {
                        ForEach(SelectionTriggerMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.large)
                    .frame(width: PreferenceMetrics.controlWidth, alignment: .trailing)
                }

                SettingDivider()

                SettingRow(
                    icon: "doc.on.clipboard",
                    title: "剪贴板回退",
                    detail: "Accessibility 取词失败时，临时模拟 ⌘C 复制选中文本并尽量恢复原剪贴板。关闭后完全不触碰剪贴板，但部分应用将无法划词。"
                ) {
                    Toggle("", isOn: $clipboardFallback)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.large)
                        .frame(width: PreferenceMetrics.controlWidth, alignment: .trailing)
                }

                SettingDivider()

                SettingRow(
                    icon: "nosign",
                    title: "忽略应用列表",
                    detail: "每行填写一个 Bundle ID（如 com.microsoft.VSCode），在这些应用中不自动划词；也可从菜单栏一键加入当前应用。"
                ) {
                    TextEditor(text: $ignoredBundleIDsText)
                        .font(.system(size: AppUI.FontSize.small, design: .monospaced))
                        .foregroundStyle(AppUI.textPrimary)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(width: PreferenceMetrics.controlWidth, height: 76)
                        .appSurface(
                            background: AppUI.surfaceSoft,
                            radius: AppUI.controlRadius,
                            border: AppUI.buttonBorder
                        )
                }
            }

            SettingsSection(title: "全局快捷键", subtitle: "在任意应用中通过快捷键快速调用核心功能。") {
                SettingRow(
                    icon: "keyboard",
                    title: "启用全局快捷键",
                    detail: "暂停/恢复监听 \(GlobalHotKeyManager.monitoringShortcutLabel) · 翻译选中 \(GlobalHotKeyManager.translateSelectionShortcutLabel) · 手动输入 \(GlobalHotKeyManager.manualInputShortcutLabel) · 截图 \(GlobalHotKeyManager.screenshotShortcutLabel) · 贴图 \(GlobalHotKeyManager.overlayShortcutLabel)"
                ) {
                    Toggle("", isOn: $globalHotKeysEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.large)
                        .frame(width: PreferenceMetrics.controlWidth, alignment: .trailing)
                }
            }
        }
    }

    private var speechSection: some View {
        SettingsSection(title: "语音朗读", subtitle: "优先使用 DeepSeek TTS 流式合成；未配置 Key 时可自动回退到 macOS 本地离线语音。") {
            SettingRow(icon: "key", title: "语音 API Key", detail: "选填，保存在系统钥匙串（TTS_API_KEY），用于调用 DeepSeek 流式语音接口。") {
                secretField(
                    placeholder: "sk-... (留空则使用系统离线语音)",
                    text: $ttsApiKey,
                    isRevealed: $showTTSAPIKey
                )
            }
            SettingDivider()
            SettingRow(icon: "waveform", title: "本地离线语音兜底", detail: "未填写语音 API Key 时，使用 macOS 系统自带语音朗读原文与译文（免费离线）。") {
                Toggle("", isOn: $ttsSystemFallback)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.large)
                    .frame(width: PreferenceMetrics.controlWidth, alignment: .trailing)
            }
            SettingDivider()
            SettingRow(icon: "person.wave.2", title: "DeepSeek 人声", detail: "选择 DeepSeek TTS 合成人声；支持中、英、日、韩等多语种自动识别。") {
                Picker("", selection: $ttsVoice) {
                    ForEach(voiceOptions) { voice in
                        Text(voice.displayName).tag(voice.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.large)
                .frame(width: PreferenceMetrics.controlWidth, alignment: .trailing)
            }
            SettingDivider()
            SettingRow(icon: "speaker.wave.2", title: "单词自动发音", detail: "单词释义完成后自动朗读原词。") {
                Toggle("", isOn: $ttsAutoPlay)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.large)
                    .frame(width: PreferenceMetrics.controlWidth, alignment: .trailing)
            }
            SettingDivider()
            SettingRow(icon: "link.badge.plus", title: "语音 Endpoint", detail: "留空使用 DeepSeek 官方接口（/v1/tools/tts）。") {
                TextField(SpeechService.defaultEndpoint, text: $ttsBaseURL)
                    .preferenceTextField()
            }
        }
    }

    private var voiceOptions: [SpeechService.VoiceOption] {
        var options = SpeechService.availableVoices
        let trimmed = ttsVoice.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, SpeechService.voiceOption(for: trimmed) == nil {
            options.append(SpeechService.VoiceOption(id: trimmed, displayName: "自定义 (\(trimmed))"))
        }
        return options
    }

    private var languageSection: some View {
        VStack(spacing: AppUI.Space.l) {
            SettingsSection(title: "语言与外观", subtitle: "源语言可自动检测；目标语言保持明确，翻译方向更稳定。") {
                SettingRow(icon: "text.viewfinder", title: "源语言", detail: "划词文本的原始语言。") {
                    Picker("", selection: $sourceLang) {
                        ForEach(Languages.sourceOptions, id: \.code) { option in
                            Text(option.name).tag(option.code)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.large)
                    .frame(width: PreferenceMetrics.controlWidth, alignment: .trailing)
                }
                SettingDivider()
                SettingRow(icon: "character.book.closed", title: "目标语言", detail: "译文输出语言。") {
                    Picker("", selection: $targetLang) {
                        ForEach(Languages.targetOptions, id: \.code) { option in
                            Text(option.name).tag(option.code)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.large)
                    .frame(width: PreferenceMetrics.controlWidth, alignment: .trailing)
                }
                SettingDivider()
                SettingRow(icon: "paintpalette", title: "外观主题", detail: "控制浮窗、历史记录和偏好设置窗口的明暗外观。") {
                    Picker("", selection: $theme) {
                        ForEach(Theme.allCases, id: \.rawValue) { theme in
                            Text(theme.displayName).tag(theme)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.large)
                    .frame(width: PreferenceMetrics.controlWidth, alignment: .trailing)
                }
                SettingDivider()
                SettingRow(icon: "rectangle", title: "极简浮窗", detail: "紧凑悬浮卡片，仅显示译文与快捷工具栏，隐藏原文编辑区与语言切换栏。") {
                    Toggle("", isOn: Binding(
                        get: { floatingWindowMode == .minimal },
                        set: { floatingWindowMode = $0 ? .minimal : .standard }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.large)
                    .frame(width: PreferenceMetrics.controlWidth, alignment: .trailing)
                }
            }

            SettingsSection(title: "通用与隐私", subtitle: "控制自启动与本地历史保存行为。") {
                SettingRow(
                    icon: "clock.arrow.circlepath",
                    title: "自动保存翻译历史",
                    detail: "关闭后不再将新的翻译结果写入本地历史数据库，已有记录不受影响。"
                ) {
                    Toggle("", isOn: $historyAutoSave)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.large)
                        .frame(width: PreferenceMetrics.controlWidth, alignment: .trailing)
                }

                SettingDivider()

                SettingRow(
                    icon: "power",
                    title: "登录时自动启动",
                    detail: LaunchAtLoginManager.isAvailable
                        ? "开机登录 macOS 时自动在菜单栏启动 AutoTranslator。"
                        : "仅打包后的 .app 支持设置登录时自动启动。"
                ) {
                    Toggle("", isOn: $launchAtLogin)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.large)
                        .disabled(!LaunchAtLoginManager.isAvailable)
                        .frame(width: PreferenceMetrics.controlWidth, alignment: .trailing)
                }
            }
        }
    }

    private func secretField(placeholder: String,
                             text: Binding<String>,
                             isRevealed: Binding<Bool>) -> some View {
        HStack(spacing: AppUI.Space.xs) {
            Group {
                if isRevealed.wrappedValue {
                    TextField(placeholder, text: text)
                } else {
                    SecureField(placeholder, text: text)
                }
            }
            .textFieldStyle(.plain)
            .font(.system(size: AppUI.FontSize.small, design: .monospaced))
            .foregroundStyle(AppUI.textPrimary)

            Button {
                isRevealed.wrappedValue.toggle()
            } label: {
                Image(systemName: isRevealed.wrappedValue ? "eye.slash" : "eye")
                    .font(.system(size: 12))
                    .foregroundStyle(AppUI.textMuted)
            }
            .buttonStyle(.plain)
            .help(isRevealed.wrappedValue ? "隐藏密钥" : "显示密钥")
            .accessibilityLabel(isRevealed.wrappedValue ? "隐藏密钥" : "显示密钥")
        }
        .padding(.horizontal, AppUI.Space.s)
        .frame(width: PreferenceMetrics.controlWidth, height: PreferenceMetrics.controlHeight)
        .appSurface(
            background: AppUI.surfaceSoft,
            radius: AppUI.controlRadius,
            border: AppUI.buttonBorder
        )
    }

    private func runConnectionTest() {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBaseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        isTestingConnection = true
        connectionTestMessage = nil

        Task {
            do {
                try await LLMTranslator.testConnection(
                    apiKey: trimmedKey,
                    model: trimmedModel.isEmpty ? nil : trimmedModel,
                    baseURL: trimmedBaseURL.isEmpty ? nil : trimmedBaseURL
                )
                isTestingConnection = false
                connectionTestSucceeded = true
                connectionTestMessage = "连接成功，接口与模型响应正常。"
            } catch {
                isTestingConnection = false
                connectionTestSucceeded = false
                connectionTestMessage = "连接失败：\(String(error.localizedDescription.prefix(70)))"
            }
        }
    }

    private var footer: some View {
        HStack(spacing: AppUI.Space.l) {
            VStack(alignment: .leading, spacing: AppUI.Space.xs) {
                HStack(spacing: AppUI.Space.s) {
                    Text("配置文件")
                        .font(.system(size: AppUI.FontSize.micro, weight: .semibold))
                        .foregroundStyle(AppUI.textMuted)
                    if !statusText.isEmpty {
                        Label(statusText, systemImage: "checkmark.circle.fill")
                            .font(.system(size: AppUI.FontSize.micro, weight: .medium))
                            .foregroundStyle(AppUI.teal)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                HStack(spacing: AppUI.Space.xs) {
                    Text(configPath)
                        .font(.system(size: AppUI.FontSize.micro, design: .monospaced))
                        .foregroundStyle(AppUI.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(configPath)

                    Button {
                        let url = URL(fileURLWithPath: configPath)
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } label: {
                        Image(systemName: "arrow.up.forward.app")
                            .font(.system(size: 11))
                            .foregroundStyle(AppUI.textMuted)
                    }
                    .buttonStyle(.plain)
                    .help("在访达中显示配置文件")
                    .accessibilityLabel("在访达中显示配置文件")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: AppUI.Space.s) {
                Button("关闭") {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.bordered)
                .controlSize(.large)
                .tint(AppUI.textSecondary)
                .frame(minWidth: 72, minHeight: 44)

                Button("保存") {
                    save()
                }
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(AppUI.accent)
                .frame(minWidth: 72, minHeight: 44)
            }
        }
        .padding(.horizontal, AppUI.Space.xxl)
        .padding(.vertical, AppUI.Space.m)
        .background(AppUI.surface)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(AppUI.cardBorder)
                .frame(height: 1)
        }
    }

    private func save() {
        var target = targetLang
        if target == "auto" {
            target = Languages.defaultTargetCode
        }
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespaces)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBaseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTTSKey = ttsApiKey.trimmingCharacters(in: .whitespaces)
        let trimmedTTSVoice = ttsVoice.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTTSBaseURL = ttsBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)

        onSave(PreferencesSavePayload(
            backend: backend,
            apiKey: trimmedKey.isEmpty ? nil : trimmedKey,
            model: trimmedModel.isEmpty ? nil : trimmedModel,
            baseURL: trimmedBaseURL.isEmpty ? nil : trimmedBaseURL,
            ttsApiKey: trimmedTTSKey.isEmpty ? nil : trimmedTTSKey,
            ttsAutoPlay: ttsAutoPlay,
            ttsSystemFallback: ttsSystemFallback,
            ttsVoice: trimmedTTSVoice.isEmpty ? nil : trimmedTTSVoice,
            ttsBaseURL: trimmedTTSBaseURL.isEmpty ? nil : trimmedTTSBaseURL,
            sourceLang: sourceLang,
            targetLang: target,
            theme: theme,
            floatingWindowMode: floatingWindowMode,
            clipboardFallback: clipboardFallback,
            selectionTriggerMode: selectionTriggerMode,
            ignoredBundleIDsText: ignoredBundleIDsText,
            globalHotKeysEnabled: globalHotKeysEnabled,
            historyAutoSave: historyAutoSave,
            launchAtLogin: launchAtLogin
        ))
        withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
            statusText = "已保存 \(timestamp())"
        }
    }

    private func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: Date())
    }
}

private struct SettingsSection<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: AppUI.Space.m) {
            VStack(alignment: .leading, spacing: AppUI.Space.xs) {
                Text(title)
                    .font(.system(size: AppUI.FontSize.section, weight: .semibold))
                    .foregroundStyle(AppUI.textPrimary)
                Text(subtitle)
                    .font(.system(size: AppUI.FontSize.small))
                    .foregroundStyle(AppUI.textSecondary)
            }
            content
        }
        .padding(AppUI.Space.l)
        .appSurface(shadow: true)
    }
}

private struct SettingRow<Content: View>: View {
    let icon: String
    let title: String
    let detail: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: AppUI.Space.l) {
            HStack(spacing: AppUI.Space.m) {
                SymbolBadge(symbol: icon, tint: AppUI.textSecondary, background: AppUI.surfaceSoft, size: 30)
                VStack(alignment: .leading, spacing: AppUI.Space.xs) {
                    Text(title)
                        .font(.system(size: AppUI.FontSize.base, weight: .semibold))
                        .foregroundStyle(AppUI.textPrimary)
                    Text(detail)
                        .font(.system(size: AppUI.FontSize.small))
                        .foregroundStyle(AppUI.textSecondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(minWidth: 206, maxWidth: .infinity, alignment: .leading)

            content
        }
        .frame(minHeight: 46)
    }
}

private struct SettingDivider: View {
    var body: some View {
        Rectangle()
            .fill(AppUI.cardBorder)
            .frame(height: 1)
    }
}

private extension View {
    func preferenceTextField() -> some View {
        textFieldStyle(.plain)
            .font(.system(size: AppUI.FontSize.small, design: .monospaced))
            .foregroundStyle(AppUI.textPrimary)
            .padding(.horizontal, AppUI.Space.s)
            .frame(width: PreferenceMetrics.controlWidth, height: PreferenceMetrics.controlHeight)
            .appSurface(
                background: AppUI.surfaceSoft,
                radius: AppUI.controlRadius,
                border: AppUI.buttonBorder
            )
    }
}
