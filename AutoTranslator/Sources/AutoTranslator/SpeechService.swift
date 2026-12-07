import AVFoundation
import Accelerate
import Foundation
import NaturalLanguage

@MainActor
final class SpeechService {
    nonisolated struct VoiceOption: Identifiable, Equatable, Sendable {
        let id: String
        let displayName: String
    }

    nonisolated struct PCMStreamFormat: Equatable, Sendable {
        let sampleRate: Double
        let channels: Int
        let bitsPerSample: Int
        let blockAlign: Int
    }

    struct Configuration: Equatable, Sendable {
        let apiKey: String
        let endpoint: URL
        let voice: String
        let format: String
        let sampleRate: Int
    }

    nonisolated static let defaultVoice = "stella"
    nonisolated static let defaultEndpoint = "https://api.deepseek.com/v1/tools/tts"
    nonisolated static let defaultAudioFormat = "wav"
    nonisolated static let defaultSampleRate = 24000

    nonisolated static let availableVoices: [VoiceOption] = [
        VoiceOption(id: "stella", displayName: "海星 Stella（女声 · 默认）"),
        VoiceOption(id: "tide", displayName: "暗潮 Tide（男声）"),
    ]

    nonisolated private static let deepSeekTTSPath = "/v1/tools/tts"
    nonisolated private static let legacyVoices: Set<String> = [
        "longanyang",
        "male-qn-qingse",
    ]
    nonisolated private static let legacyModels: Set<String> = [
        "cosyvoice-v3-flash",
        "MiniMax/speech-2.8-turbo",
    ]
    nonisolated private static let legacyEndpointFragments: [String] = [
        "/api/v1/services/audio/tts/SpeechSynthesizer",
        "/api/v1/services/aigc/multimodal-generation/generation",
    ]

    private nonisolated static let sharedSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 90
        return URLSession(configuration: config)
    }()

    /// 复用同一个 AVAudioEngine 实例，避免每次发音都销毁并立即重建引擎。
    /// 销毁与重建之间若无间隔（命中音频缓存即时重放时尤为明显），CoreAudio
    /// 尚未异步释放上一个引擎的输出节点，新引擎会静默无声——表现为“第二次划词不发音、
    /// 等十几秒后又正常”。保持引擎常驻可彻底规避该竞态。
    private let streamingPlayer = StreamingAudioPlayer()
    private let systemSpeaker = SystemSpeechPlayer()
    private var lastPlaybackUsedSystemTTS = false

    /// 当音频真正开始播放时回调（主线程）。供上层把朗读状态从「准备中」翻为「播放中」，
    /// 不再依赖固定估时——长句也能在真实播放期间持续显示播放态。
    var onPlaybackStarted: (() -> Void)?

    init() {
        streamingPlayer.onPlaybackStarted = { [weak self] in
            self?.onPlaybackStarted?()
        }
        systemSpeaker.onPlaybackStarted = { [weak self] in
            self?.onPlaybackStarted?()
        }
    }

    private struct CachedSpeechAudio {
        let format: PCMStreamFormat
        let pcmChunks: [Data]
    }

    /// 缓存最近合成的 PCM 音频块：避免对同一文本（如词典自动朗读高频词）重复请求 TTS。
    /// 单条上限 8MB、按总字节数封顶 32MB，避免长文本播报时占用过大内存。
    private var capturedChunks: [Data] = []
    private var capturedBytes = 0
    private var captureDisabled = false
    private var capturedFormat: PCMStreamFormat?
    private let audioCache = LRUCache<String, CachedSpeechAudio>(capacity: 32, totalCostLimit: 32 * 1024 * 1024)
    nonisolated private static let maxCacheableAudioBytes = 8 * 1024 * 1024

    /// DeepSeek TTS 单次请求最多 10,000 个计费字符、请求体最大 64 KiB。
    /// 为降低超长文本单次合成超时风险并严守上限，超长文本在句末标点处分段依次流式播报，
    /// 常规长度（≤ 3500 计费字符）保持单请求流式直出。
    nonisolated private static let maxTotalInputLength = 10000
    nonisolated private static let speechSegmentSoftLimit = 2000
    nonisolated private static let speechSegmentHardLimit = 3500
    nonisolated private static let maxSegmentUTF8Bytes = 24000

    nonisolated private static let firstStreamFlushBytes = 2400
    nonisolated private static let steadyStreamFlushBytes = 9600

    func speak(_ text: String, languageHint: String) async throws {
        let input = Self.normalizedInput(text)
        guard !input.isEmpty else { return }

        stop()
        lastPlaybackUsedSystemTTS = false

        let apiKey = Self.resolvedOptionalValue(envKey: "TTS_API_KEY", configKey: .ttsKey)
        if apiKey.isEmpty, Self.isSystemFallbackEnabled() {
            lastPlaybackUsedSystemTTS = true
            let voiceLanguage = Self.systemVoiceLanguage(for: input, languageHint: languageHint)
            try await systemSpeaker.speak(input, languageCode: voiceLanguage)
            return
        }

        let config = try resolveConfiguration()
        let cacheKey = Self.audioCacheKey(
            endpoint: config.endpoint.absoluteString,
            voice: config.voice,
            format: config.format,
            input: input
        )

        do {
            if let cached = audioCache.value(forKey: cacheKey) {
                try streamingPlayer.configure(format: cached.format)
                for chunk in cached.pcmChunks {
                    try Task.checkCancellation()
                    try streamingPlayer.enqueuePCM(chunk)
                }
                return
            }

            resetCapture()
            for segment in Self.splitIntoSpeechSegments(input) {
                try Task.checkCancellation()
                try await streamSpeechSegment(segment, config: config)
            }
            try Task.checkCancellation()
            storeCapturedAudio(forKey: cacheKey)
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        resetCapture()
        streamingPlayer.stopPlayback()
        systemSpeaker.stop()
    }

    /// 当前正在播放音频的剩余时长（秒）；无播放时返回 nil。
    /// 系统 TTS 会直接 await 到播完，故返回 0；流式 PCM 按已排队帧数/采样率精确推算。
    func currentPlaybackRemainingDuration() -> TimeInterval? {
        if lastPlaybackUsedSystemTTS {
            return 0
        }
        return streamingPlayer.remainingPlaybackDuration
    }

    static func isSystemFallbackEnabled() -> Bool {
        let raw = resolvedOptionalValue(envKey: "TTS_SYSTEM_FALLBACK", configKey: .ttsSystemFallback)
            .lowercased()
        guard !raw.isEmpty else { return true }
        return !["0", "false", "no", "off"].contains(raw)
    }

    nonisolated static func systemVoiceLanguage(for text: String, languageHint: String) -> String {
        switch languageHint {
        case "zh-CN": return "zh-CN"
        case "zh-TW": return "zh-TW"
        case "en": return "en-US"
        case "ja": return "ja-JP"
        case "ko": return "ko-KR"
        case "fr": return "fr-FR"
        case "de": return "de-DE"
        case "es": return "es-ES"
        case "pt": return "pt-BR"
        case "ru": return "ru-RU"
        case "ar": return "ar-SA"
        default:
            break
        }

        if LanguageHeuristics.containsJapaneseKana(text) {
            return "ja-JP"
        }
        if LanguageHeuristics.isLikelyChinese(text) {
            return "zh-CN"
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        switch recognizer.dominantLanguage {
        case .simplifiedChinese: return "zh-CN"
        case .traditionalChinese: return "zh-TW"
        case .japanese: return "ja-JP"
        case .korean: return "ko-KR"
        case .french: return "fr-FR"
        case .german: return "de-DE"
        case .spanish: return "es-ES"
        case .portuguese: return "pt-BR"
        case .russian: return "ru-RU"
        case .arabic: return "ar-SA"
        case .english: return "en-US"
        default: return "en-US"
        }
    }

    // MARK: - Capture & Cache

    private func resetCapture() {
        capturedChunks = []
        capturedBytes = 0
        captureDisabled = false
        capturedFormat = nil
    }

    private func captureAndEnqueue(_ pcmData: Data, format: PCMStreamFormat) throws {
        guard !pcmData.isEmpty else { return }
        if !captureDisabled {
            if let existingFormat = capturedFormat, existingFormat != format {
                capturedChunks = []
                capturedBytes = 0
                captureDisabled = true
            } else if capturedBytes + pcmData.count <= Self.maxCacheableAudioBytes {
                capturedFormat = format
                capturedChunks.append(pcmData)
                capturedBytes += pcmData.count
            } else {
                // 超过单条缓存上限后立即放弃并释放本条累计块，防止超长播报内存持续增长。
                capturedChunks = []
                capturedBytes = 0
                captureDisabled = true
            }
        }
        try streamingPlayer.configure(format: format)
        try streamingPlayer.enqueuePCM(pcmData)
    }

    private func storeCapturedAudio(forKey key: String) {
        let chunks = capturedChunks
        let format = capturedFormat
        let total = capturedBytes
        resetCapture()

        guard let format,
              !chunks.isEmpty,
              total > 0,
              total <= Self.maxCacheableAudioBytes else {
            return
        }
        audioCache.setValue(
            CachedSpeechAudio(format: format, pcmChunks: chunks),
            forKey: key,
            cost: total
        )
    }

    // MARK: - Streaming Request

    private enum StreamFormatResolution {
        case awaitWAVHeader
        case known(PCMStreamFormat)
        case sniffWAVOrPCM(fallback: PCMStreamFormat)
    }

    private func streamSpeechSegment(_ input: String, config: Configuration) async throws {
        let request = try Self.speechRequest(
            input: input,
            apiKey: config.apiKey,
            endpoint: config.endpoint,
            voice: config.voice,
            format: config.format
        )
        let (bytes, response) = try await Self.sharedSession.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let bodyData = try await Self.collectPrefix(bytes, maxBytes: 2048)
            let detail = Self.extractHTTPErrorDetail(from: bodyData)
            if detail.isEmpty {
                throw RuntimeError("TTS API HTTP \(http.statusCode)")
            }
            throw RuntimeError("TTS API HTTP \(http.statusCode): \(detail)")
        }

        let contentType = (response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Type")?
            .lowercased() ?? ""
        AppLog.debug("DeepSeek TTS 响应 Content-Type: \(contentType.isEmpty ? "<empty>" : contentType)")

        if contentType.contains("application/json") || contentType.contains("text/") {
            let bodyData = try await Self.collectPrefix(bytes, maxBytes: 4096)
            let detail = Self.extractHTTPErrorDetail(from: bodyData)
            throw RuntimeError(detail.isEmpty ? "TTS API 返回非音频响应" : "TTS API 返回错误: \(detail)")
        }

        let fallbackPCM = PCMStreamFormat(
            sampleRate: Double(config.sampleRate),
            channels: 1,
            bitsPerSample: 16,
            blockAlign: 2
        )
        var resolution: StreamFormatResolution
        if contentType.contains("audio/pcm") {
            resolution = .known(fallbackPCM)
        } else if contentType.contains("audio/wav")
                    || contentType.contains("audio/wave")
                    || contentType.contains("audio/x-wav") {
            resolution = .awaitWAVHeader
        } else if config.format == "pcm" {
            resolution = .sniffWAVOrPCM(fallback: fallbackPCM)
        } else {
            resolution = .awaitWAVHeader
        }

        var resolvedFormat: PCMStreamFormat?
        if case .known(let pcmFormat) = resolution {
            resolvedFormat = pcmFormat
        }

        var wavParser = StreamingWAVParser()
        var buffer = Data()
        buffer.reserveCapacity(Self.steadyStreamFlushBytes + 1024)
        var segmentHasAudio = false

        for try await byte in bytes {
            buffer.append(byte)

            if resolvedFormat == nil {
                switch resolution {
                case .known(let pcmFormat):
                    resolvedFormat = pcmFormat
                case .sniffWAVOrPCM(let fallback):
                    guard buffer.count >= 4 else { continue }
                    if Self.fourCC(buffer, at: 0) == "RIFF" {
                        resolution = .awaitWAVHeader
                        if buffer.count >= 12 {
                            resolvedFormat = try wavParser.consumeHeader(from: &buffer)
                        }
                    } else {
                        resolvedFormat = fallback
                    }
                case .awaitWAVHeader:
                    if buffer.count >= 4, Self.fourCC(buffer, at: 0) != "RIFF" {
                        if buffer.first == UInt8(ascii: "{") {
                            let rest = try await Self.collectPrefix(bytes, maxBytes: 4096 - buffer.count)
                            buffer.append(rest)
                            let detail = Self.extractHTTPErrorDetail(from: buffer)
                            throw RuntimeError(detail.isEmpty ? "TTS API 返回异常" : "TTS API 返回错误: \(detail)")
                        }
                        throw RuntimeError("TTS WAV 响应头无效")
                    }
                    if buffer.count >= 12 {
                        resolvedFormat = try wavParser.consumeHeader(from: &buffer)
                    }
                }
            }

            guard let activeFormat = resolvedFormat else { continue }
            let threshold = streamingPlayer.hasStarted
                ? Self.steadyStreamFlushBytes
                : Self.firstStreamFlushBytes
            if buffer.count >= threshold {
                try Task.checkCancellation()
                let flushed = try flushAlignedFrames(from: &buffer, format: activeFormat)
                if flushed {
                    segmentHasAudio = true
                }
            }
        }

        try Task.checkCancellation()

        if resolvedFormat == nil {
            switch resolution {
            case .known(let pcmFormat):
                resolvedFormat = pcmFormat
            case .sniffWAVOrPCM(let fallback):
                if !buffer.isEmpty {
                    if buffer.count >= 4, Self.fourCC(buffer, at: 0) == "RIFF" {
                        resolvedFormat = try wavParser.consumeHeader(from: &buffer)
                    } else {
                        resolvedFormat = fallback
                    }
                }
            case .awaitWAVHeader:
                if buffer.count >= 12 {
                    resolvedFormat = try wavParser.consumeHeader(from: &buffer)
                }
            }
        }

        if let activeFormat = resolvedFormat,
           try flushAlignedFrames(from: &buffer, format: activeFormat) {
            segmentHasAudio = true
        }

        guard segmentHasAudio else {
            throw RuntimeError("TTS API 未返回有效音频数据")
        }
    }

    private func flushAlignedFrames(from buffer: inout Data, format: PCMStreamFormat) throws -> Bool {
        let bytesPerFrame = max(1, format.blockAlign)
        let alignedCount = (buffer.count / bytesPerFrame) * bytesPerFrame
        guard alignedCount > 0 else { return false }

        let chunk = Data(buffer.prefix(alignedCount))
        buffer.removeSubrange(0..<alignedCount)
        try captureAndEnqueue(chunk, format: format)
        return true
    }

    // MARK: - Streaming Audio Player

    private final class StreamingAudioPlayer {
        private let engine = AVAudioEngine()
        private let playerNode = AVAudioPlayerNode()
        private var currentFormat: PCMStreamFormat?
        private var pcmFormat: AVAudioFormat?
        private var bytesPerFrame = 2
        private var channelCount = 1
        private var scheduledFrameCount = 0
        private(set) var hasStarted = false

        var onPlaybackStarted: (() -> Void)?
        private var playbackStartUptime: TimeInterval = 0

        init() {
            engine.attach(playerNode)
        }

        var remainingPlaybackDuration: TimeInterval? {
            guard hasStarted, let pcmFormat, pcmFormat.sampleRate > 0 else { return nil }
            let total = Double(scheduledFrameCount) / pcmFormat.sampleRate
            let elapsed = ProcessInfo.processInfo.systemUptime - playbackStartUptime
            return max(0, total - elapsed)
        }

        func stopPlayback() {
            playerNode.stop()
            scheduledFrameCount = 0
            hasStarted = false
        }

        func configure(format streamFormat: PCMStreamFormat) throws {
            guard streamFormat.bitsPerSample == 16 else {
                throw RuntimeError("TTS 流式播放仅支持 16-bit PCM")
            }
            guard streamFormat.channels > 0,
                  streamFormat.channels <= 2,
                  streamFormat.sampleRate > 0,
                  streamFormat.blockAlign > 0 else {
                throw RuntimeError("TTS 流式音频格式无效")
            }

            if currentFormat == streamFormat, pcmFormat != nil {
                return
            }

            guard let avFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: streamFormat.sampleRate,
                channels: AVAudioChannelCount(streamFormat.channels),
                interleaved: false
            ) else {
                throw RuntimeError("无法创建 TTS 流式音频格式")
            }

            if engine.isRunning {
                playerNode.stop()
            }
            currentFormat = streamFormat
            pcmFormat = avFormat
            bytesPerFrame = streamFormat.blockAlign
            channelCount = streamFormat.channels
            engine.connect(playerNode, to: engine.mainMixerNode, format: avFormat)
            engine.prepare()
            AppLog.debug(
                "TTS 流式播放器初始化 sampleRate=\(Int(streamFormat.sampleRate)) channels=\(streamFormat.channels) blockAlign=\(streamFormat.blockAlign)"
            )
        }

        func enqueuePCM(_ data: Data) throws {
            guard let pcmFormat else {
                throw RuntimeError("TTS 流式音频格式未初始化")
            }

            let byteCount = (data.count / bytesPerFrame) * bytesPerFrame
            guard byteCount > 0 else { return }
            let frameCount = byteCount / bytesPerFrame
            guard let buffer = AVAudioPCMBuffer(
                pcmFormat: pcmFormat,
                frameCapacity: AVAudioFrameCount(frameCount)
            ) else {
                throw RuntimeError("无法创建 TTS 流式音频缓冲区")
            }

            buffer.frameLength = AVAudioFrameCount(frameCount)
            guard let channelData = buffer.floatChannelData else {
                throw RuntimeError("无法写入 TTS 流式音频缓冲区")
            }

            let sampleCount = frameCount * channelCount
            var scale: Float = 1.0 / 32768.0
            let convertedFromUnaligned: Bool = data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                guard let base = raw.baseAddress else { return false }
                let alignment = MemoryLayout<Int16>.alignment
                guard Int(bitPattern: base) % alignment == 0 else {
                    return true
                }
                let int16Base = base.assumingMemoryBound(to: Int16.self)
                convertInt16Samples(int16Base, frameCount: frameCount, channelData: channelData, scale: &scale)
                return false
            }

            if convertedFromUnaligned {
                var aligned = [Int16](repeating: 0, count: sampleCount)
                _ = aligned.withUnsafeMutableBytes { dst in
                    data.copyBytes(to: dst, count: byteCount)
                }
                aligned.withUnsafeBufferPointer { src in
                    guard let base = src.baseAddress else { return }
                    convertInt16Samples(base, frameCount: frameCount, channelData: channelData, scale: &scale)
                }
            }

            if !engine.isRunning {
                try engine.start()
            }
            if !playerNode.isPlaying {
                playerNode.play()
            }
            playerNode.scheduleBuffer(buffer, completionHandler: nil)
            scheduledFrameCount += frameCount
            AppLog.debug("TTS 流式播放器排队 frames=\(frameCount) totalFrames=\(scheduledFrameCount)")
            if !hasStarted {
                playbackStartUptime = ProcessInfo.processInfo.systemUptime
                hasStarted = true
                onPlaybackStarted?()
            }
        }

        private func convertInt16Samples(
            _ int16Base: UnsafePointer<Int16>,
            frameCount: Int,
            channelData: UnsafePointer<UnsafeMutablePointer<Float>>,
            scale: inout Float
        ) {
            for channel in 0..<channelCount {
                vDSP_vflt16(
                    int16Base + channel,
                    vDSP_Stride(channelCount),
                    channelData[channel],
                    1,
                    vDSP_Length(frameCount)
                )
                vDSP_vsmul(
                    channelData[channel],
                    1,
                    &scale,
                    channelData[channel],
                    1,
                    vDSP_Length(frameCount)
                )
            }
        }
    }

    // MARK: - System Offline TTS Player

    @MainActor
    private final class SystemSpeechPlayer: NSObject, AVSpeechSynthesizerDelegate {
        private let synthesizer = AVSpeechSynthesizer()
        private var continuation: CheckedContinuation<Void, Error>?
        var onPlaybackStarted: (() -> Void)?

        override init() {
            super.init()
            synthesizer.delegate = self
        }

        func speak(_ text: String, languageCode: String) async throws {
            stop()
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = AVSpeechSynthesisVoice(language: languageCode)
                ?? AVSpeechSynthesisVoice(language: "en-US")
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate

            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                    if Task.isCancelled {
                        cont.resume(throwing: CancellationError())
                        return
                    }
                    self.continuation = cont
                    self.synthesizer.speak(utterance)
                }
            } onCancel: {
                Task { @MainActor [weak self] in
                    self?.stop(withError: CancellationError())
                }
            }
        }

        func stop(withError error: Error? = nil) {
            if synthesizer.isSpeaking || synthesizer.isPaused {
                synthesizer.stopSpeaking(at: .immediate)
            }
            if let cont = continuation {
                continuation = nil
                if let error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume()
                }
            }
        }

        nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                           didStart utterance: AVSpeechUtterance) {
            Task { @MainActor [weak self] in
                self?.onPlaybackStarted?()
            }
        }

        nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                           didFinish utterance: AVSpeechUtterance) {
            Task { @MainActor [weak self] in
                guard let self, let cont = self.continuation else { return }
                self.continuation = nil
                cont.resume()
            }
        }

        nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                           didCancel utterance: AVSpeechUtterance) {
            Task { @MainActor [weak self] in
                guard let self, let cont = self.continuation else { return }
                self.continuation = nil
                cont.resume(throwing: CancellationError())
            }
        }
    }

    // MARK: - Configuration & Helpers

    private func resolveConfiguration() throws -> Configuration {
        let apiKey = Self.resolvedOptionalValue(envKey: "TTS_API_KEY", configKey: .ttsKey)
        guard !apiKey.isEmpty else {
            throw RuntimeError("未设置 DeepSeek TTS API Key，请在偏好设置 > 语音中填写")
        }

        let rawEndpoint = Self.normalizedStoredEndpoint(
            Self.resolvedOptionalValue(envKey: "TTS_BASE_URL", configKey: .ttsBaseURL)
        )
        let endpointString = rawEndpoint.isEmpty ? Self.defaultEndpoint : Self.normalizeEndpoint(rawEndpoint)
        guard let endpoint = URL(string: endpointString),
              let scheme = endpoint.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              endpoint.host != nil else {
            throw RuntimeError("TTS Endpoint 无效: \(endpointString)")
        }

        let rawVoice = Self.normalizedStoredVoice(
            Self.resolvedOptionalValue(envKey: "TTS_VOICE", configKey: .ttsVoice)
        )
        let voice = rawVoice.isEmpty ? Self.defaultVoice : rawVoice

        let format = Self.normalizedAudioFormat(
            ProcessInfo.processInfo.environment["TTS_AUDIO_FORMAT"]
        )
        let sampleRate = Self.resolvedIntConfigValue("TTS_SAMPLE_RATE", fallback: Self.defaultSampleRate)

        return Configuration(
            apiKey: apiKey,
            endpoint: endpoint,
            voice: voice,
            format: format,
            sampleRate: sampleRate
        )
    }

    private static func resolvedOptionalValue(envKey: String, configKey: ConfigStore.Key) -> String {
        let envValue = ProcessInfo.processInfo.environment[envKey]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !envValue.isEmpty {
            return envValue
        }
        return ConfigStore.shared.get(configKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    nonisolated private static func resolvedIntConfigValue(_ envKey: String, fallback: Int) -> Int {
        let value = ProcessInfo.processInfo.environment[envKey]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let parsed = Int(value), parsed > 0 else { return fallback }
        return parsed
    }

    nonisolated static func voiceOption(for id: String) -> VoiceOption? {
        availableVoices.first { $0.id == id }
    }

    nonisolated static func normalizedStoredModel(_ value: String?) -> String {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return legacyModels.contains(trimmed) ? "" : trimmed
    }

    nonisolated static func normalizedStoredVoice(_ value: String?) -> String {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return legacyVoices.contains(trimmed) ? "" : trimmed
    }

    nonisolated static func normalizedStoredEndpoint(_ value: String?) -> String {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return "" }
        if legacyEndpointFragments.contains(where: { trimmed.contains($0) }) {
            return ""
        }
        if URL(string: trimmed)?.host?.lowercased() == "dashscope.aliyuncs.com" {
            return ""
        }
        return trimmed
    }

    nonisolated static func normalizedAudioFormat(_ value: String?) -> String {
        let normalized = (value ?? "")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespacesAndNewlines))
            .lowercased()
        switch normalized {
        case "pcm":
            return "pcm"
        case "wav", "":
            return defaultAudioFormat
        default:
            return defaultAudioFormat
        }
    }

    nonisolated static func normalizeEndpoint(_ value: String) -> String {
        var normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        while normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        guard !normalized.isEmpty else {
            return defaultEndpoint
        }
        if normalized.hasSuffix(deepSeekTTSPath) || normalized.hasSuffix("/tools/tts") {
            return normalized
        }
        guard let components = URLComponents(string: normalized),
              let scheme = components.scheme,
              let host = components.host else {
            return normalized
        }

        let port = components.port.map { ":\($0)" } ?? ""
        let root = "\(scheme)://\(host)\(port)"
        if host.lowercased() == "api.deepseek.com" {
            return root + deepSeekTTSPath
        }
        if normalized.hasSuffix("/v1") {
            return normalized + "/tools/tts"
        }
        if components.path.isEmpty || components.path == "/" {
            return root + deepSeekTTSPath
        }
        return normalized
    }

    nonisolated static func audioCacheKey(
        endpoint: String,
        voice: String,
        format: String,
        input: String
    ) -> String {
        "\(endpoint)|\(voice)|\(format)|\(input)"
    }

    nonisolated static func speechRequest(
        input: String,
        apiKey: String,
        endpoint: URL,
        voice: String,
        format: String,
        filterMarkdown: Bool = true
    ) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 60

        let body: [String: Any] = [
            "text": input,
            "voice_id": voice,
            "format": format,
            "filter_markdown": filterMarkdown,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    nonisolated private static func normalizedInput(_ text: String) -> String {
        let trimmed = text
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxTotalInputLength else { return trimmed }
        return String(trimmed.prefix(maxTotalInputLength))
    }

    /// 按 DeepSeek TTS 计费字符近似规则统计长度（汉字计 2，其余计 1）。
    nonisolated static func billedCharCount(_ text: String) -> Int {
        text.reduce(0) { $0 + billedCharWeight($1) }
    }

    nonisolated private static func billedCharWeight(_ char: Character) -> Int {
        for scalar in char.unicodeScalars {
            let value = scalar.value
            if (0x4E00...0x9FFF).contains(value)
                || (0x3400...0x4DBF).contains(value)
                || (0xF900...0xFAFF).contains(value)
                || (0x20000...0x2A6DF).contains(value)
                || (0x2A700...0x2EBEF).contains(value) {
                return 2
            }
        }
        return 1
    }

    /// 超过分段阈值时优先在句末标点切分，既满足 DeepSeek 单次 10,000 计费字符和
    /// 64 KiB 请求体限制，又避免超长文本单次合成超时。
    nonisolated static func splitIntoSpeechSegments(_ text: String) -> [String] {
        guard billedCharCount(text) > speechSegmentHardLimit
                || text.utf8.count > maxSegmentUTF8Bytes else {
            return [text]
        }

        let terminators: Set<Character> = ["。", "！", "？", "；", "…", ".", "!", "?", ";", "\n"]
        var segments: [String] = []
        var current = ""
        var weightedLength = 0
        var utf8Length = 0

        func flush() {
            let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                segments.append(trimmed)
            }
            current = ""
            weightedLength = 0
            utf8Length = 0
        }

        for char in text {
            let charWeight = billedCharWeight(char)
            let charBytes = char.utf8.count
            if !current.isEmpty,
               (weightedLength + charWeight > speechSegmentHardLimit
                || utf8Length + charBytes > maxSegmentUTF8Bytes) {
                flush()
            }
            current.append(char)
            weightedLength += charWeight
            utf8Length += charBytes

            if weightedLength >= speechSegmentHardLimit || utf8Length >= maxSegmentUTF8Bytes {
                flush()
            } else if weightedLength >= speechSegmentSoftLimit, terminators.contains(char) {
                flush()
            }
        }
        flush()
        return segments.isEmpty ? [text] : segments
    }

    nonisolated private static func collectPrefix(
        _ bytes: URLSession.AsyncBytes,
        maxBytes: Int
    ) async throws -> Data {
        guard maxBytes > 0 else { return Data() }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count >= maxBytes { break }
        }
        return data
    }

    nonisolated private static func extractHTTPErrorDetail(from data: Data) -> String {
        guard !data.isEmpty else { return "" }
        if let json = try? JSONSerialization.jsonObject(with: data),
           let message = findErrorMessage(in: json) {
            return String(message.prefix(200))
        }
        let raw = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return String(raw.prefix(200))
    }

    nonisolated static func findErrorMessage(in value: Any) -> String? {
        if let dictionary = value as? [String: Any] {
            for key in ["message", "detail", "error_message"] {
                if let string = dictionary[key] as? String, !string.isEmpty {
                    return string
                }
            }
            if let error = dictionary["error"] {
                if let string = error as? String, !string.isEmpty {
                    return string
                }
                if let found = findErrorMessage(in: error) {
                    return found
                }
            }
            for child in dictionary.values {
                if let found = findErrorMessage(in: child) {
                    return found
                }
            }
        }

        if let array = value as? [Any] {
            for child in array {
                if let found = findErrorMessage(in: child) {
                    return found
                }
            }
        }

        return nil
    }

    // MARK: - Streaming WAV Header Parser

    nonisolated struct StreamingWAVParser {
        private var format: PCMStreamFormat?

        mutating func consumeHeader(from buffer: inout Data) throws -> PCMStreamFormat? {
            guard buffer.count >= 12 else { return nil }
            guard SpeechService.fourCC(buffer, at: 0) == "RIFF",
                  SpeechService.fourCC(buffer, at: 8) == "WAVE" else {
                throw RuntimeError("TTS WAV 响应头无效")
            }

            var offset = 12
            var parsedFormat = format
            let base = buffer.startIndex

            while offset + 8 <= buffer.count {
                guard let chunkID = SpeechService.fourCC(buffer, at: offset) else {
                    return nil
                }
                let chunkSize = SpeechService.readUInt32LE(buffer, at: offset + 4)
                let chunkDataStart = offset + 8

                if chunkID == "data" {
                    guard let resolved = parsedFormat else {
                        throw RuntimeError("TTS WAV 缺少 fmt 格式块")
                    }
                    buffer.removeSubrange(base..<(base + chunkDataStart))
                    format = resolved
                    return resolved
                }

                guard chunkSize <= 1_048_576 else {
                    throw RuntimeError("TTS WAV 子块异常（\(chunkID) size=\(chunkSize)）")
                }

                let paddedSize = Int(chunkSize) + Int(chunkSize % 2)
                let nextOffset = chunkDataStart + paddedSize
                guard nextOffset <= buffer.count else {
                    format = parsedFormat
                    return nil
                }

                if chunkID == "fmt " {
                    guard chunkSize >= 16 else {
                        throw RuntimeError("TTS WAV fmt 块长度无效")
                    }
                    let audioFormat = SpeechService.readUInt16LE(buffer, at: chunkDataStart)
                    guard audioFormat == 1 else {
                        throw RuntimeError("TTS 流式播放仅支持 PCM WAV（audioFormat=\(audioFormat)）")
                    }
                    let channels = Int(SpeechService.readUInt16LE(buffer, at: chunkDataStart + 2))
                    let sampleRate = Double(SpeechService.readUInt32LE(buffer, at: chunkDataStart + 4))
                    let blockAlign = Int(SpeechService.readUInt16LE(buffer, at: chunkDataStart + 12))
                    let bitsPerSample = Int(SpeechService.readUInt16LE(buffer, at: chunkDataStart + 14))
                    guard bitsPerSample == 16,
                          channels > 0,
                          channels <= 2,
                          sampleRate > 0,
                          blockAlign > 0 else {
                        throw RuntimeError("TTS WAV 音频参数无效")
                    }
                    parsedFormat = PCMStreamFormat(
                        sampleRate: sampleRate,
                        channels: channels,
                        bitsPerSample: bitsPerSample,
                        blockAlign: blockAlign
                    )
                }

                offset = nextOffset
            }

            format = parsedFormat
            return nil
        }
    }

    nonisolated fileprivate static func fourCC(_ data: Data, at offset: Int) -> String? {
        let start = data.startIndex + offset
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        return String(data: data.subdata(in: start..<(start + 4)), encoding: .ascii)
    }

    nonisolated fileprivate static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { return 0 }
        let base = data.startIndex + offset
        return UInt32(data[base])
            | (UInt32(data[base + 1]) << 8)
            | (UInt32(data[base + 2]) << 16)
            | (UInt32(data[base + 3]) << 24)
    }

    nonisolated fileprivate static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= data.count else { return 0 }
        let base = data.startIndex + offset
        return UInt16(data[base])
            | (UInt16(data[base + 1]) << 8)
    }
}
