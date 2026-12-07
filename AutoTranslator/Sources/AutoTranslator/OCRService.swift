import Foundation
import ImageIO
import Vision

final class OCRService {
    private nonisolated static let subprocessTimeout: TimeInterval = 45

    func recognizeText(inFileAt imageURL: URL,
                       imageWidth: Int,
                       imageHeight: Int,
                       sourceLanguage: String) async throws -> String {
        var subprocessFailure: Error?
        do {
            let text = try await recognizeTextOutOfProcess(
                inFileAt: imageURL,
                sourceLanguage: sourceLanguage
            )
            AppLog.debug("OCR 子进程完成 image=\(imageWidth)x\(imageHeight) chars=\(text.count)")
            return text
        } catch {
            subprocessFailure = error
            AppLog.debug("OCR 子进程失败，尝试主进程识别: \(Self.logMessage(from: error.localizedDescription))")
        }

        do {
            return try await recognizeTextInProcess(
                inFileAt: imageURL,
                imageWidth: imageWidth,
                imageHeight: imageHeight,
                sourceLanguage: sourceLanguage
            )
        } catch {
            let subprocessMessage = subprocessFailure
                .map { Self.logMessage(from: $0.localizedDescription) }
                ?? "未知"
            AppLog.error("OCR 识别失败: 子进程=\(subprocessMessage); 主进程=\(error.localizedDescription)")
            throw error
        }
    }

    static func recognizeTextForCommandLine(inFileAt imageURL: URL,
                                            sourceLanguage: String) throws -> String {
        try recognizeTextSynchronously(inFileAt: imageURL, sourceLanguage: sourceLanguage)
    }

    // MARK: - 结构化识别（贴图翻译用：保留每行边界框）

    /// 结构化识别：返回每行文本 + 图像像素边界框（左上原点）。
    /// 与纯文本路径一致：优先子进程（JSON 落盘绕开 stdout 框架日志噪音），失败回退主进程。
    func recognizeTextLines(inFileAt imageURL: URL,
                            imageWidth: Int,
                            imageHeight: Int,
                            sourceLanguage: String) async throws -> OCRStructuredResult {
        var subprocessFailure: Error?
        do {
            let result = try await recognizeStructuredOutOfProcess(
                inFileAt: imageURL,
                sourceLanguage: sourceLanguage
            )
            AppLog.debug("结构化 OCR 子进程完成 image=\(result.width)x\(result.height) lines=\(result.lines.count)")
            return result
        } catch {
            subprocessFailure = error
            AppLog.debug("结构化 OCR 子进程失败，尝试主进程识别: \(Self.logMessage(from: error.localizedDescription))")
        }

        do {
            return try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    autoreleasepool {
                        do {
                            let result = try Self.recognizeStructuredSynchronously(
                                inFileAt: imageURL,
                                imageWidth: imageWidth,
                                imageHeight: imageHeight,
                                sourceLanguage: sourceLanguage
                            )
                            AppLog.debug("结构化 OCR 主进程回退完成 lines=\(result.lines.count)")
                            continuation.resume(returning: result)
                        } catch {
                            continuation.resume(throwing: error)
                        }
                    }
                }
            }
        } catch {
            let subprocessMessage = subprocessFailure
                .map { Self.logMessage(from: $0.localizedDescription) }
                ?? "未知"
            AppLog.error("结构化 OCR 识别失败: 子进程=\(subprocessMessage); 主进程=\(error.localizedDescription)")
            throw error
        }
    }

    /// 子进程入口（main.swift `--structured --output` 调用）：同步识别并返回结构化结果。
    static func recognizeStructuredForCommandLine(inFileAt imageURL: URL,
                                                  sourceLanguage: String) throws -> OCRStructuredResult {
        guard let dimensions = imagePixelDimensions(at: imageURL) else {
            throw ScreenCaptureError.failed("无法读取图像尺寸")
        }
        return try recognizeStructuredSynchronously(
            inFileAt: imageURL,
            imageWidth: dimensions.width,
            imageHeight: dimensions.height,
            sourceLanguage: sourceLanguage
        )
    }

    private func recognizeStructuredOutOfProcess(inFileAt imageURL: URL,
                                                 sourceLanguage: String) async throws -> OCRStructuredResult {
        guard let executableURL = Bundle.main.executableURL else {
            throw ScreenCaptureError.failed("无法定位 OCR 子进程可执行文件")
        }

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AutoTranslator-OCR-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let result = try await ProcessRunner.run(
            executableURL: executableURL,
            arguments: [
                "--autotranslator-ocr",
                "--image", imageURL.path,
                "--source-language", sourceLanguage,
                "--structured",
                "--output", outputURL.path,
            ],
            timeout: Self.subprocessTimeout
        )

        let stderrMessage = Self.logMessage(from: result.stderr)
        if !stderrMessage.isEmpty {
            AppLog.debug("结构化 OCR 子进程 stderr: \(stderrMessage)")
        }

        guard result.terminationStatus == 0 else {
            let message = stderrMessage.isEmpty
                ? "OCR 子进程退出码 \(result.terminationStatus)"
                : "OCR 子进程退出码 \(result.terminationStatus): \(stderrMessage)"
            throw ScreenCaptureError.failed(String(message.prefix(200)))
        }

        let data = try Data(contentsOf: outputURL)
        return try JSONDecoder().decode(OCRStructuredResult.self, from: data)
    }

    private nonisolated static func recognizeStructuredSynchronously(inFileAt imageURL: URL,
                                                                     imageWidth: Int,
                                                                     imageHeight: Int,
                                                                     sourceLanguage: String) throws -> OCRStructuredResult {
        let attempts = recognitionLanguageAttempts(for: sourceLanguage)
        var attemptSummaries: [String] = []

        for languages in attempts {
            let request = makeTextRequest(languages: languages)
            let handler = VNImageRequestHandler(url: imageURL, options: [:])
            try handler.perform([request])
            let observations = request.results ?? []
            attemptSummaries.append(
                "file/\(languages.isEmpty ? "default" : languages.joined(separator: "+")):\(observations.count)"
            )

            let lines = structuredLines(
                from: observations,
                imageWidth: imageWidth,
                imageHeight: imageHeight
            )
            if !lines.isEmpty {
                AppLog.debug("结构化 OCR 识别成功 languages=\(languages.isEmpty ? "default" : languages.joined(separator: "+")) lines=\(lines.count)")
                return OCRStructuredResult(width: imageWidth, height: imageHeight, lines: lines)
            }
        }

        AppLog.debug("结构化 OCR 未识别到文字 attempts=\(attemptSummaries.joined(separator: ","))")
        return OCRStructuredResult(width: imageWidth, height: imageHeight, lines: [])
    }

    private nonisolated static func structuredLines(from observations: [VNRecognizedTextObservation],
                                                    imageWidth: Int,
                                                    imageHeight: Int) -> [OCRLine] {
        sortObservationsInReadingOrder(observations)
            .compactMap { observation -> OCRLine? in
                let text = observation.topCandidates(1).first?.string
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !text.isEmpty else { return nil }
                let rect = OverlayGeometry.pixelRect(
                    fromNormalized: observation.boundingBox,
                    imageWidth: imageWidth,
                    imageHeight: imageHeight
                )
                return OCRLine(text: text, rect: rect)
            }
    }

    private nonisolated static func imagePixelDimensions(at url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            return nil
        }
        return (width, height)
    }

    private func recognizeTextOutOfProcess(inFileAt imageURL: URL,
                                           sourceLanguage: String) async throws -> String {
        guard let executableURL = Bundle.main.executableURL else {
            throw ScreenCaptureError.failed("无法定位 OCR 子进程可执行文件")
        }

        let result = try await ProcessRunner.run(
            executableURL: executableURL,
            arguments: [
                "--autotranslator-ocr",
                "--image", imageURL.path,
                "--source-language", sourceLanguage,
            ],
            timeout: Self.subprocessTimeout
        )

        let stderrMessage = Self.logMessage(from: result.stderr)
        if !stderrMessage.isEmpty {
            AppLog.debug("OCR 子进程 stderr: \(stderrMessage)")
        }

        guard result.terminationStatus == 0 else {
            let message = stderrMessage.isEmpty
                ? "OCR 子进程退出码 \(result.terminationStatus)"
                : "OCR 子进程退出码 \(result.terminationStatus): \(stderrMessage)"
            throw ScreenCaptureError.failed(String(message.prefix(200)))
        }

        let rawOutput = String(data: result.stdout, encoding: .utf8) ?? ""
        let output = Self.sanitizedRecognizedText(rawOutput)
        if output != rawOutput {
            AppLog.debug("已清理 OCR stdout 中的系统框架日志 rawChars=\(rawOutput.count) cleanChars=\(output.count)")
        }
        return output
    }

    private func recognizeTextInProcess(inFileAt imageURL: URL,
                                        imageWidth: Int,
                                        imageHeight: Int,
                                        sourceLanguage: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                autoreleasepool {
                    do {
                        let text = try Self.recognizeTextSynchronously(
                            inFileAt: imageURL,
                            sourceLanguage: sourceLanguage
                        )
                        AppLog.debug("OCR 主进程回退完成 image=\(imageWidth)x\(imageHeight) chars=\(text.count)")
                        continuation.resume(returning: text)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }

    func recognizeText(in image: CGImage, imageURL: URL?, sourceLanguage: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                autoreleasepool {
                    do {
                        let attempts = Self.recognitionLanguageAttempts(for: sourceLanguage)
                        var attemptSummaries: [String] = []

                        if let imageURL {
                            for languages in attempts {
                                let result = try Self.recognizeText(inFileAt: imageURL, languages: languages)
                                attemptSummaries.append(
                                    "file/\(result.languages.isEmpty ? "default" : result.languages.joined(separator: "+")):\(result.observationCount)"
                                )
                                let text = Self.sanitizedRecognizedText(result.text)
                                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    AppLog.debug("OCR 识别成功 source=file image=\(image.width)x\(image.height) languages=\(result.languages.isEmpty ? "default" : result.languages.joined(separator: "+")) observations=\(result.observationCount) chars=\(text.count)")
                                    continuation.resume(returning: text)
                                    return
                                }
                            }
                        }

                        for languages in attempts {
                            let result = try Self.recognizeText(in: image, languages: languages)
                            attemptSummaries.append(
                                "cgImage/\(result.languages.isEmpty ? "default" : result.languages.joined(separator: "+")):\(result.observationCount)"
                            )
                            let text = Self.sanitizedRecognizedText(result.text)
                            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                AppLog.debug("OCR 识别成功 source=cgImage image=\(image.width)x\(image.height) languages=\(result.languages.isEmpty ? "default" : result.languages.joined(separator: "+")) observations=\(result.observationCount) chars=\(text.count)")
                                continuation.resume(returning: text)
                                return
                            }
                        }

                        AppLog.debug("OCR 未识别到文字 image=\(image.width)x\(image.height) attempts=\(attemptSummaries.joined(separator: ","))")
                        continuation.resume(returning: "")
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }

    func recognizeText(in image: CGImage, sourceLanguage: String) async throws -> String {
        try await recognizeText(in: image, imageURL: nil, sourceLanguage: sourceLanguage)
    }

    private nonisolated static func recognizeTextSynchronously(inFileAt imageURL: URL,
                                                               sourceLanguage: String) throws -> String {
        let attempts = recognitionLanguageAttempts(for: sourceLanguage)
        var attemptSummaries: [String] = []

        for languages in attempts {
            let result = try recognizeText(inFileAt: imageURL, languages: languages)
            attemptSummaries.append(
                "file/\(result.languages.isEmpty ? "default" : result.languages.joined(separator: "+")):\(result.observationCount)"
            )
            let text = sanitizedRecognizedText(result.text)
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                AppLog.debug("OCR 识别成功 source=file languages=\(result.languages.isEmpty ? "default" : result.languages.joined(separator: "+")) observations=\(result.observationCount) chars=\(text.count)")
                return text
            }
        }

        AppLog.debug("OCR 未识别到文字 attempts=\(attemptSummaries.joined(separator: ","))")
        return ""
    }

    private nonisolated static func recognizeText(inFileAt url: URL,
                                                  languages: [String]) throws -> RecognitionResult {
        let request = makeTextRequest(languages: languages)
        let handler = VNImageRequestHandler(url: url, options: [:])
        try handler.perform([request])
        return recognitionResult(from: request)
    }

    private nonisolated static func recognizeText(in image: CGImage,
                                                  languages: [String]) throws -> RecognitionResult {
        let request = makeTextRequest(languages: languages)
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
        return recognitionResult(from: request)
    }

    private nonisolated static func makeTextRequest(languages: [String]) -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.minimumTextHeight = 0

        let supportedLanguages = supportedLanguages(from: languages, request: request)
        if !supportedLanguages.isEmpty {
            request.recognitionLanguages = supportedLanguages
        }

        return request
    }

    private nonisolated static func recognitionResult(from request: VNRecognizeTextRequest) -> RecognitionResult {
        let observations = request.results ?? []
        let lines = sortObservationsInReadingOrder(observations)
            .compactMap { observation -> String? in
                let text = observation.topCandidates(1).first?.string
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return text.isEmpty ? nil : text
            }

        return RecognitionResult(
            text: lines.joined(separator: "\n"),
            languages: request.recognitionLanguages,
            observationCount: observations.count
        )
    }

    private struct RecognitionResult {
        let text: String
        let languages: [String]
        let observationCount: Int
    }

    /// 两阶段视觉行阅读排序：避免带容差的排序比较器违背严格弱序（传递性）。
    private nonisolated static func sortObservationsInReadingOrder(
        _ observations: [VNRecognizedTextObservation]
    ) -> [VNRecognizedTextObservation] {
        guard observations.count > 1 else { return observations }
        // Vision 归一化坐标为左下原点：midY 越大越靠上。
        let byY = observations.sorted { lhs, rhs in
            if lhs.boundingBox.midY != rhs.boundingBox.midY {
                return lhs.boundingBox.midY > rhs.boundingBox.midY
            }
            return lhs.boundingBox.minX < rhs.boundingBox.minX
        }
        var rows: [[VNRecognizedTextObservation]] = []
        for obs in byY {
            if var lastRow = rows.last,
               let anchor = lastRow.first,
               abs(obs.boundingBox.midY - anchor.boundingBox.midY) <= 0.025 {
                lastRow.append(obs)
                rows[rows.count - 1] = lastRow
            } else {
                rows.append([obs])
            }
        }
        return rows.flatMap { row in
            row.sorted { lhs, rhs in
                if lhs.boundingBox.minX != rhs.boundingBox.minX {
                    return lhs.boundingBox.minX < rhs.boundingBox.minX
                }
                return lhs.boundingBox.midY > rhs.boundingBox.midY
            }
        }
    }

    /// 首轮合并源语言与常用识别语种一次识别；空结果时再以系统默认语种兜底一轮，
    /// 避免空图时串行执行 4~8 轮高开销 `.accurate` 识别。
    private nonisolated static func recognitionLanguageAttempts(for sourceLanguage: String) -> [[String]] {
        var primary: [String] = []
        if let language = visionLanguageCode(for: sourceLanguage) {
            primary.append(language)
        }
        for fallback in ["zh-Hans", "zh-Hant", "en-US"] where !primary.contains(fallback) {
            primary.append(fallback)
        }
        return [primary, []]
    }

    private nonisolated static func supportedLanguages(from candidates: [String],
                                                       request: VNRecognizeTextRequest) -> [String] {
        guard !candidates.isEmpty else { return [] }
        guard let supported = try? request.supportedRecognitionLanguages() else {
            return candidates
        }
        return candidates.filter { supported.contains($0) }
    }

    private nonisolated static func visionLanguageCode(for languageCode: String) -> String? {
        switch languageCode {
        case "zh-CN": return "zh-Hans"
        case "zh-TW": return "zh-Hant"
        case "en": return "en-US"
        case "ja": return "ja-JP"
        case "ko": return "ko-KR"
        case "fr": return "fr-FR"
        case "de": return "de-DE"
        case "es": return "es-ES"
        case "pt": return "pt-BR"
        case "ru": return "ru-RU"
        case "ar": return "ar-SA"
        default: return nil
        }
    }

    private nonisolated static func logMessage(from data: Data) -> String {
        guard let text = String(data: data, encoding: .utf8) else { return "" }
        return logMessage(from: text)
    }

    private nonisolated static func logMessage(from text: String) -> String {
        text
            .components(separatedBy: .newlines)
            .map { line in
                line
                    .replacingOccurrences(of: "[AutoTranslator]", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }
            .joined(separator: " | ")
    }

    private nonisolated static func sanitizedRecognizedText(_ text: String) -> String {
        var cleaned = text.replacingOccurrences(of: "\u{00A0}", with: " ")

        cleaned = replacingRegex(
            #"Unable to find a valid E5 in provided path .*? @ GetE5PathFromCompositeBundle"#,
            in: cleaned,
            with: ""
        )
        cleaned = replacingRegex(
            #"\[AutoTranslator\][^\r\n]*(\r?\n)?"#,
            in: cleaned,
            with: ""
        )

        let lines = cleaned
            .components(separatedBy: .newlines)
            .filter { line in
                let lowered = line.lowercased()
                return !lowered.contains("textrecognition.framework")
                    && !lowered.contains("gete5pathfromcompositebundle")
                    && !lowered.contains(".mlmodelc.bundle")
            }

        return lines
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private nonisolated static func replacingRegex(_ pattern: String,
                                                   in text: String,
                                                   with replacement: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: pattern,
            options: [.dotMatchesLineSeparators]
        ) else {
            return text
        }

        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(
            in: text,
            options: [],
            range: range,
            withTemplate: replacement
        )
    }
}
