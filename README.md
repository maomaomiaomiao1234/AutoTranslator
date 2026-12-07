# AutoTranslator

AutoTranslator 是一款常驻 macOS 菜单栏的划词翻译工具。在任意应用中选中文字，即可通过浮窗查看译文；也支持手动输入、截图 OCR、单词释义、语音朗读和翻译历史。

- macOS 13.0+
- Swift 5 / AppKit / SwiftUI
- 菜单栏应用，无 Dock 图标

## 功能

- **划词翻译与防误触**：鼠标选中文字后自动弹出翻译浮窗，支持切换触发方式（自动划词 / 按住 `⌥` / 按住 `⌘` / 仅快捷键触发）以及自定义忽略应用列表（菜单栏可一键忽略当前应用）。优先通过 Accessibility API 获取选区，失败时临时模拟 `⌘C` 并在读取后恢复原剪贴板内容（剪贴板回退可在偏好设置中关闭）。
- **手动输入**：从菜单栏或全局快捷键 `⌃⌥I` 打开「翻译输入…」，直接输入或修改原文后提交翻译。
- **截图翻译与贴图翻译**：支持普通截图 OCR（`⌃⌥S`）与原位贴图翻译（`⌃⌥O`），OCR 在独立子进程中执行，降低主进程的内存压力。
- **单词词典**：选中单个单词时优先查询 macOS 系统词典；未命中时由当前后端生成简明释义。
- **三种翻译后端**：支持 OpenAI 兼容的大模型接口（内置常用服务商预设与连接测试）、Google 翻译，以及 macOS 15+ 的 Apple 系统翻译。
- **流式输出**：大模型后端支持流式返回，浮窗随内容自动调整高度。
- **语音朗读**：支持朗读原文与译文，点击播报中的按钮可随时停止。配置 DeepSeek TTS Key 时使用流式人声（`Stella` / `Tide`）；未配置 Key 时默认自动回退到 macOS 本地离线语音（`AVSpeechSynthesizer`），可配置单词释义完成后自动播放。
- **翻译历史**：本地保存结果，支持搜索、收藏、朗读、浮窗重译、复制、删除、隐私开关（暂停自动记录 / 一键清空全部）与后台异步导入导出（Markdown、HTML、分页 PDF、JSON）。
- **结果缓存**：使用 O(1) LRU 缓存复用相同文本、语言和后端的翻译结果；点击刷新按钮可强制绕过缓存重新生成。
- **浮窗定制**：支持固定窗口、切换语言、交换翻译方向、复制内容、重新翻译、标准/极简模式、开机自启动以及跟随系统/浅色/深色主题。
- **全局快捷键**：`⌃⌥E` 暂停/恢复划词监听、`⌃⌥T` 翻译当前选中文本、`⌃⌥I` 手动输入、`⌃⌥S` 截图翻译、`⌃⌥O` 贴图翻译（可在偏好设置中统一开关）。

当前支持自动检测源语言，以及中文简体、中文繁体、英语、日语、韩语、法语、德语、西班牙语、葡萄牙语、俄语和阿拉伯语。目标语言不包含「自动检测」。

## 翻译后端

| 后端 | 系统要求 | API Key | 特点 |
| --- | --- | --- | --- |
| 大模型 | macOS 13+ | 需要 | OpenAI 兼容 `/chat/completions` 接口，支持流式翻译和词典释义 |
| Google 翻译 | macOS 13+ | 不需要 | 使用 Google Translate Web 接口，非流式，需要网络 |
| Apple 系统翻译 | macOS 15+ | 不需要 | 使用系统 Translation 框架；对应语言模型就绪后可离线使用 |

默认选择大模型后端。未配置大模型 API Key 时：macOS 15+ 自动改用 Apple 系统翻译（本机完成，不发送文本到第三方）并通知；更早的系统会在翻译时提示先配置 API Key 或切换后端。应用不会把文本静默发送给未选择的服务。

> Google 后端使用的是非官方公开 Web 接口，可能受到网络环境、访问频率或服务变更影响，不适合依赖稳定 SLA 的生产场景；仅在用户显式选择该后端时才会使用。

## 环境要求

- macOS 13.0 或更高版本
- 完整安装的 Xcode，且包含 macOS 15 或更高版本 SDK（当前工作区已使用 Xcode 27 beta 验证）
- 使用大模型后端时，需要兼容 OpenAI Chat Completions API 的服务
- 使用语音朗读时，需要在「偏好设置 > 语音」中填写 DeepSeek API Key（`TTS_API_KEY`）

## 构建与运行

### 使用 Xcode

```bash
open AutoTranslator.xcodeproj
```

选择 `AutoTranslator` scheme 后按 `⌘R` 运行。若签名失败，请在 Target 的 **Signing & Capabilities** 中选择自己的开发团队，或清空仓库作者的 Team 设置。

### 生成并安装本地应用

仓库提供了本地构建脚本。它会执行 Release 构建、对产物进行 ad-hoc 签名、安装到 `/Applications/AutoTranslator.app`，并自动清理临时构建产物与旧副本（确保系统里只保留这一份应用）：

```bash
sh scripts/build-local.sh
open /Applications/AutoTranslator.app
```

脚本优先使用 `/Applications/Xcode-beta.app`，其次使用 `/Applications/Xcode.app`。也可以显式指定 Xcode：

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  sh scripts/build-local.sh
```

### 运行测试

```bash
xcodebuild test \
  -project AutoTranslator.xcodeproj \
  -scheme AutoTranslator \
  -destination 'platform=macOS'
```

> **当前仓库限制**：`.gitignore` 中包含 `*.xcodeproj/`，因此工程文件虽然存在于当前本地工作区，但没有纳入 Git。纯净克隆只会得到源码，无法直接执行上述构建命令。若要发布仓库，应先将 `AutoTranslator.xcodeproj` 纳入版本控制；否则需要新建 macOS App 工程并加入 `AutoTranslator/`、`AutoTranslatorTests/` 和 `AutoTranslatorUITests/`。

## 首次运行

1. 启动 AutoTranslator。应用会显示在菜单栏，不会出现在 Dock 中。
2. 按提示授予「辅助功能」权限；授权后划词翻译会自动开始工作，无需重启应用。授权前，「翻译输入」「截图翻译」「翻译历史」等菜单功能仍可正常使用，菜单栏也提供「打开辅助功能设置…」入口。
3. 如需截图翻译，再授予「屏幕与系统音频录制」权限。
4. 从菜单栏打开「偏好设置…」，选择翻译后端和语言。使用大模型时请填写 API Key、模型和 Base URL。
5. 在其他应用中拖动选择文字，松开鼠标后即可看到翻译浮窗。

### 权限用途

| 权限 | 用途 |
| --- | --- |
| 辅助功能 | 监听全局鼠标事件、读取选中文字，并在必要时模拟复制快捷键（可关闭） |
| 屏幕与系统音频录制 | 仅在主动使用「截图翻译」时截取用户框选的屏幕区域，用于本机 OCR |
| 通知 | 显示后端切换、暂停监听和配置保存等状态 |

辅助功能权限是划词监听的前提。未授权时应用不会退出，而是驻留菜单栏等待授权，授权到位后自动启用划词。

## 使用方法

点击菜单栏中的翻译图标可以：

- 切换大模型、Google 或 Apple 系统翻译后端
- 打开「翻译输入…」手动提交文本
- 发起截图翻译
- 打开翻译历史
- 暂停或恢复划词监听
- 切换主题并打开偏好设置

浮窗中可以修改原文、切换语言、交换翻译方向、切换后端、重新翻译、朗读、复制、收藏、固定或关闭窗口。单个单词会自动进入词典模式，其他文本按普通翻译处理。

## 配置

推荐通过菜单栏的「偏好设置…」管理配置。非敏感配置保存在：

```text
~/Library/Application Support/AutoTranslator/config.json
```

API Key 不会以明文写入该文件，而是合并保存在 macOS Keychain 的 `AutoTranslatorSecrets` 条目中。翻译历史使用 SQLite 分页存储在：

```text
~/Library/Application Support/AutoTranslator/history.sqlite3
```

历史窗口每次只把当前页（默认 100 条）载入内存，窗口关闭后会释放这一页；收藏数量不会影响常驻内存。历史默认保留最近 500 条非收藏记录，收藏记录不受此上限影响。升级时旧版 `history.json` 会自动迁移，并改名为 `history.json.migrated-backup` 保留备份。导入历史时会按照原文、语言、后端和记录类型合并重复项，并保留收藏状态。

### 环境变量

配置也可以通过环境变量传入。进程环境变量的优先级高于本地配置：

| 变量 | 说明 | 默认值 |
| --- | --- | --- |
| `TRANSLATOR_BACKEND` | `llm`、`google` 或 `apple` | `llm`；无 Key 时 macOS 15+ 改用 `apple`，否则提示配置 |
| `CLIPBOARD_FALLBACK` | `0`、`false`、`no` 或 `off` 时关闭剪贴板回退取词 | 开启 |
| `DEEPSEEK_API_KEY` | 大模型 API Key | 无 |
| `LLM_API_KEY` | 通用大模型 API Key，作为上一项的候选 | 无 |
| `DASHSCOPE_API_KEY` | DashScope Key，也可作为大模型和 TTS 的候选 | 无 |
| `LLM_MODEL` | OpenAI 兼容接口使用的模型 | `deepseek-v4-flash` |
| `LLM_BASE_URL` | API 根地址，填写到 `/v1` | `https://dashscope.aliyuncs.com/compatible-mode/v1` |
| `TTS_API_KEY` | DeepSeek TTS API Key，留空时默认回退系统离线语音 | 无 |
| `TTS_SYSTEM_FALLBACK` | `0`、`false`、`no` 或 `off` 时关闭系统离线语音兜底 | 开启 |
| `TTS_AUTO_PLAY` | `1`、`true`、`yes` 或 `on` 时自动朗读单词 | 关闭 |
| `TTS_VOICE` | 语音人声（`stella` 女声 / `tide` 男声） | `stella` |
| `TTS_BASE_URL` | DeepSeek TTS 接口地址 | `https://api.deepseek.com/v1/tools/tts` |
| `SELECTION_TRIGGER_MODE` | 划词触发方式：`auto`、`optionKey`、`commandKey`、`hotkeyOnly` | `auto` |
| `IGNORED_BUNDLE_IDS` | 忽略划词的应用 Bundle ID 列表（逗号分隔） | 无 |
| `GLOBAL_HOTKEYS_ENABLED` | `0`、`false`、`no` 或 `off` 时关闭全局快捷键 | 开启 |
| `HISTORY_AUTO_SAVE` | `0`、`false`、`no` 或 `off` 时停止自动保存历史 | 开启 |
| `SRC_LANG` | 源语言代码 | `auto` |
| `DEST_LANG` | 目标语言代码 | `zh-CN` |
| `THEME` | `system`、`light` 或 `dark` | `system` |
| `FLOATING_WINDOW_MODE` | `standard` 或 `minimal` | `standard` |

如果要为官方 DeepSeek 或其他兼容服务配置翻译后端，请同时修改 `LLM_BASE_URL`、`LLM_MODEL` 和对应 API Key；应用会在 Base URL 后拼接 `/chat/completions`。语音朗读独立读取 `TTS_API_KEY`，可在偏好设置的「语音」页中直接添加 Key 并选择人声。

## 项目结构

```text
AutoTranslator/
├── Sources/AutoTranslator/
│   ├── main.swift                       应用入口与 OCR 子进程入口
│   ├── AppController.swift              划词、翻译、缓存、历史与语音的核心调度
│   ├── MouseMonitor.swift               全局鼠标选择手势监听
│   ├── TextSelector.swift               Accessibility 取词与剪贴板回退
│   ├── ScreenCaptureService.swift       交互式区域截图
│   ├── OCRService.swift                 Vision OCR 与子进程调用
│   ├── SpeechService.swift              DeepSeek TTS 流式合成、播放与音频缓存
│   ├── TranslationHistoryStore.swift    历史分页状态、迁移和导入导出
│   ├── HistoryDatabase.swift            SQLite 历史持久化与分页查询
│   ├── Translators/                     LLM、Google 与 Apple 翻译后端
│   ├── UI/                              翻译浮窗、偏好设置和历史界面
│   └── macOS/                           菜单栏、Keychain、配置、授权引导与窗口控制器
├── Assets.xcassets/                     应用图标与颜色资源
└── Resources/Info.plist                 应用信息与权限用途说明

AutoTranslatorTests/                     单元测试
AutoTranslatorUITests/                   UI 测试
scripts/build-local.sh                   本地 Release 构建与 ad-hoc 签名脚本
```

## 工作流程

1. `MouseMonitor` 监听鼠标按下、拖动和抬起，判断是否形成文字选择手势。
2. `TextSelector` 优先通过 Accessibility 获取选区，失败时使用剪贴板回退。
3. `AppController` 判断请求属于普通翻译还是单词词典，并检查系统词典和 LRU 缓存。
4. 请求被发送到当前翻译后端，结果实时或一次性显示在 `FloatingWindow` 中。
5. 成功结果写入本地历史；如启用自动朗读，词典结果完成后触发 TTS。

## 已知限制

- 仅支持 macOS，依赖 AppKit、Accessibility、Vision、Carbon 和 Translation 等系统框架。
- 某些应用无法通过 Accessibility 直接提供选区，只能使用剪贴板回退；受保护内容可能完全无法读取。
- Apple 系统翻译仅在 macOS 15+ 显示，且需要系统支持对应语言对及语言模型。
- Google 翻译后端依赖非官方 Web 接口；大模型与 TTS 的可用性取决于服务商、网络和账户额度。
- 当前 Git 配置未跟踪 `.xcodeproj`，纯净克隆不能直接构建。

## 许可证

当前仓库尚未包含开源许可证。在添加 `LICENSE` 前，默认保留所有权利。
