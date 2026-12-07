//
//  AutoTranslatorTests.swift
//  AutoTranslatorTests
//
//  Created by hang w on 12/6/26.
//

import AppKit
import Foundation
import Testing
@testable import AutoTranslator

struct LLMTranslatorEndpointTests {
    @Test
    func recognizesOpenRouterBaseURLs() {
        #expect(LLMTranslator.isOpenRouterBaseURL("https://openrouter.ai/api/v1"))
        #expect(LLMTranslator.isOpenRouterBaseURL("https://OPENROUTER.AI/api/v1/"))
        #expect(LLMTranslator.isOpenRouterBaseURL("https://api.openrouter.ai/v1"))
    }

    @Test
    func rejectsLookalikeOpenRouterHosts() {
        #expect(!LLMTranslator.isOpenRouterBaseURL("https://openrouter.ai.example.com/api/v1"))
        #expect(!LLMTranslator.isOpenRouterBaseURL("https://notopenrouter.ai/api/v1"))
        #expect(!LLMTranslator.isOpenRouterBaseURL("not a URL"))
    }

    @Test
    func recognizesOfficialDeepSeekBaseURLs() {
        #expect(LLMTranslator.isOfficialDeepSeekBaseURL("https://api.deepseek.com"))
        #expect(LLMTranslator.isOfficialDeepSeekBaseURL("https://API.DEEPSEEK.COM/v1/"))
    }

    @Test
    func rejectsLookalikeDeepSeekHosts() {
        #expect(!LLMTranslator.isOfficialDeepSeekBaseURL("https://api.deepseek.com.example.com"))
        #expect(!LLMTranslator.isOfficialDeepSeekBaseURL("https://deepseek.com"))
        #expect(!LLMTranslator.isOfficialDeepSeekBaseURL("not a URL"))
    }
}

struct LLMStreamParserTests {
    private func chunk(token: String? = nil, finishReason: String? = nil) -> String {
        var choice: [String: Any] = ["delta": token.map { ["content": $0] } ?? [:]]
        choice["finish_reason"] = finishReason ?? NSNull()
        let data = try! JSONSerialization.data(withJSONObject: ["choices": [choice]])
        return "data: " + String(data: data, encoding: .utf8)!
    }

    @Test
    func normalStreamYieldsTokensAndValidates() throws {
        var parser = LLMStreamParser()
        #expect(try parser.consume(line: chunk(token: "你")) == "你")
        #expect(try parser.consume(line: chunk(token: "好")) == "好")
        #expect(try parser.consume(line: chunk(finishReason: "stop")) == nil)
        #expect(try parser.consume(line: "data: [DONE]") == nil)
        try parser.validateCompletion()
    }

    @Test
    func doneMarkerAloneIsNotProofOfCompleteness() throws {
        var parser = LLMStreamParser()
        _ = try parser.consume(line: chunk(token: "半截"))
        _ = try parser.consume(line: "data: [DONE]")
        #expect(throws: (any Error).self) { try parser.validateCompletion() }
    }

    @Test
    func lengthTruncationFailsEvenWithDoneMarker() throws {
        var parser = LLMStreamParser()
        _ = try parser.consume(line: chunk(token: "被截断的"))
        _ = try parser.consume(line: chunk(finishReason: "length"))
        _ = try parser.consume(line: "data: [DONE]")
        #expect(throws: (any Error).self) { try parser.validateCompletion() }
    }

    @Test
    func interruptedStreamWithoutCompletionFails() throws {
        var parser = LLMStreamParser()
        _ = try parser.consume(line: chunk(token: "网络中断前的内容"))
        #expect(throws: (any Error).self) { try parser.validateCompletion() }
    }

    @Test
    func emptyStreamWithoutTokensPassesValidation() throws {
        let parser = LLMStreamParser()
        try parser.validateCompletion()
    }

    @Test
    func inlineErrorObjectThrowsInsteadOfBeingSwallowed() throws {
        var parser = LLMStreamParser()
        let line = #"data: {"error": {"message": "insufficient quota", "code": 402}}"#
        #expect(throws: (any Error).self) { _ = try parser.consume(line: line) }
    }

    @Test
    func toleratesDataPrefixWithoutSpaceAndSkipsMalformedChunks() throws {
        var parser = LLMStreamParser()
        let noSpace = #"data:{"choices":[{"delta":{"content":"紧凑"}}]}"#
        #expect(try parser.consume(line: noSpace) == "紧凑")
        #expect(try parser.consume(line: "data: {malformed json") == nil)
        #expect(try parser.consume(line: ": keep-alive comment") == nil)
        #expect(try parser.consume(line: "") == nil)
        _ = try parser.consume(line: chunk(finishReason: "stop"))
        try parser.validateCompletion()
    }
}

struct SelectionAccessibilityStrategyTests {
    @Test
    func explicitSelectionUsesFastLocalAXWhenClipboardFallbackIsAvailable() {
        let strategy = SelectionAccessibilityStrategy.resolve(
            allowClipboardFallback: true,
            allowDeepAccessibilitySearch: true
        )

        #expect(strategy == .fastLocal)
    }

    @Test
    func clipboardOptOutPreservesFullAXSearch() {
        let strategy = SelectionAccessibilityStrategy.resolve(
            allowClipboardFallback: false,
            allowDeepAccessibilitySearch: true
        )

        #expect(strategy == .full)
    }

    @Test
    func inconclusiveClickKeepsLightweightProbe() {
        let strategy = SelectionAccessibilityStrategy.resolve(
            allowClipboardFallback: false,
            allowDeepAccessibilitySearch: false
        )

        #expect(strategy == .lightweight)
    }
}

@MainActor
struct DesignSystemColorTests {
    @Test
    func mutedTextMaintainsReadableContrastInBothAppearances() {
        let lightText = components(of: TEXT_MUTED, appearance: .aqua)
        let lightBackground = components(of: PANEL_BOTTOM, appearance: .aqua)
        let darkText = components(of: TEXT_MUTED, appearance: .darkAqua)
        let darkBackground = components(of: PANEL_BOTTOM, appearance: .darkAqua)

        #expect(contrastRatio(lightText, lightBackground) >= 4.5)
        #expect(contrastRatio(darkText, darkBackground) >= 4.5)
        #expect(lightText.red < darkText.red)
    }

    private func components(
        of color: NSColor,
        appearance name: NSAppearance.Name
    ) -> (red: CGFloat, green: CGFloat, blue: CGFloat) {
        var result: (red: CGFloat, green: CGFloat, blue: CGFloat) = (0, 0, 0)
        let appearance = NSAppearance(named: name)!
        appearance.performAsCurrentDrawingAppearance {
            guard let resolved = color.usingColorSpace(.sRGB) else { return }
            result = (resolved.redComponent, resolved.greenComponent, resolved.blueComponent)
        }
        return result
    }

    private func contrastRatio(
        _ first: (red: CGFloat, green: CGFloat, blue: CGFloat),
        _ second: (red: CGFloat, green: CGFloat, blue: CGFloat)
    ) -> CGFloat {
        let firstLuminance = relativeLuminance(first)
        let secondLuminance = relativeLuminance(second)
        return (max(firstLuminance, secondLuminance) + 0.05)
            / (min(firstLuminance, secondLuminance) + 0.05)
    }

    private func relativeLuminance(
        _ color: (red: CGFloat, green: CGFloat, blue: CGFloat)
    ) -> CGFloat {
        func linearize(_ component: CGFloat) -> CGFloat {
            if component <= 0.04045 {
                return component / 12.92
            }
            return CGFloat(pow(Double((component + 0.055) / 1.055), 2.4))
        }

        return 0.2126 * linearize(color.red)
            + 0.7152 * linearize(color.green)
            + 0.0722 * linearize(color.blue)
    }
}

struct LanguageHeuristicsTests {
    @Test
    func autoDetectedChineseUsesEnglishWhenTargetIsDefaultChinese() {
        let target = LanguageHeuristics.effectiveTargetLanguage(
            sourceLanguage: "auto",
            configuredTargetLanguage: "zh-CN",
            text: "苹果"
        )

        #expect(target == "en")
    }

    @Test
    func autoDetectedJapaneseScreenshotKeepsSimplifiedChineseTarget() {
        let screenshotText = """
        詳細については iTunes サポート
        www.apple.com/support/itunes/
        ww/へご連絡ください。
        OK
        Apple Account の設定には数分かかる場合があります。
        """

        let target = LanguageHeuristics.effectiveTargetLanguage(
            sourceLanguage: "auto",
            configuredTargetLanguage: "zh-CN",
            text: screenshotText
        )

        #expect(LanguageHeuristics.containsChinese(screenshotText))
        #expect(!LanguageHeuristics.isLikelyChinese(screenshotText))
        #expect(target == "zh-CN")
    }

    @Test
    func nonChineseOrExplicitLanguageKeepsConfiguredTarget() {
        #expect(LanguageHeuristics.effectiveTargetLanguage(
            sourceLanguage: "auto",
            configuredTargetLanguage: "zh-CN",
            text: "apple"
        ) == "zh-CN")
        #expect(LanguageHeuristics.effectiveTargetLanguage(
            sourceLanguage: "zh-CN",
            configuredTargetLanguage: "zh-CN",
            text: "苹果"
        ) == "zh-CN")
        #expect(LanguageHeuristics.effectiveTargetLanguage(
            sourceLanguage: "auto",
            configuredTargetLanguage: "ja",
            text: "苹果"
        ) == "ja")
    }

    @Test
    func chineseDictionaryEntryAlwaysUsesEnglishTarget() {
        #expect(LanguageHeuristics.effectiveDictionaryTargetLanguage(
            sourceLanguage: "zh-CN",
            configuredTargetLanguage: "ja",
            word: "翻译"
        ) == "en")
        #expect(LanguageHeuristics.effectiveDictionaryTargetLanguage(
            sourceLanguage: "auto",
            configuredTargetLanguage: "zh-CN",
            word: "translation"
        ) == "zh-CN")
    }

    @Test
    func chineseTextRequiresARealSystemDictionaryEntryForDictionaryMode() {
        #expect(!LanguageHeuristics.shouldUseDictionaryMode(
            for: "请求失败时保留系统词典结果",
            systemDefinitionAvailable: false
        ))
        #expect(LanguageHeuristics.shouldUseDictionaryMode(
            for: "翻译",
            systemDefinitionAvailable: true
        ))
        #expect(LanguageHeuristics.shouldUseDictionaryMode(
            for: "translation",
            systemDefinitionAvailable: false
        ))
    }

    @Test
    func pureKanjiJapaneseIsNotMisclassifiedAsChinese() {
        for sample in ["東京駅", "経済", "図書館", "翻訳", "電気"] {
            #expect(!LanguageHeuristics.isLikelyChinese(sample))
            #expect(LanguageHeuristics.effectiveTargetLanguage(
                sourceLanguage: "auto",
                configuredTargetLanguage: "zh-CN",
                text: sample
            ) == "zh-CN")
        }
    }

    @Test
    func englishSentenceWithFewHanCharactersKeepsChineseTarget() {
        let mixed = "See 笔记 for details about the implementation"
        #expect(!LanguageHeuristics.isLikelyChinese(mixed))
        #expect(LanguageHeuristics.effectiveTargetLanguage(
            sourceLanguage: "auto",
            configuredTargetLanguage: "zh-CN",
            text: mixed
        ) == "zh-CN")

        let mostlyChinese = "使用 Swift 开发 macOS 划词翻译应用"
        #expect(LanguageHeuristics.isLikelyChinese(mostlyChinese))
        #expect(LanguageHeuristics.effectiveTargetLanguage(
            sourceLanguage: "auto",
            configuredTargetLanguage: "zh-CN",
            text: mostlyChinese
        ) == "en")
    }

    @Test
    func katakanaMiddleDotInChineseNameDoesNotTriggerJapaneseDetection() {
        let name = "斯蒂芬・金"
        #expect(!LanguageHeuristics.containsJapaneseKana(name))
        #expect(LanguageHeuristics.isLikelyChinese(name))
        #expect(LanguageHeuristics.effectiveTargetLanguage(
            sourceLanguage: "auto",
            configuredTargetLanguage: "zh-CN",
            text: name
        ) == "en")
    }

    @Test
    func spacelessJapaneseKanaRequiresSystemDictionaryEntryForDictionaryMode() {
        #expect(!LanguageHeuristics.shouldUseDictionaryMode(
            for: "よろしくおねがいします",
            systemDefinitionAvailable: false
        ))
        #expect(LanguageHeuristics.shouldUseDictionaryMode(
            for: "ありがとう",
            systemDefinitionAvailable: true
        ))
        #expect(LanguageHeuristics.containsJapaneseKana("ｶﾀｶﾅ"))
        #expect(!LanguageHeuristics.isLikelyChinese("ｶﾀｶﾅ漢字"))
    }
}

struct DictionaryDefinitionFormatterTests {
    @Test
    func parsesPipeHeaderSectionsCircledSensesAndExamples() {
        let raw = "run | /rʌn/ | verb ① 跑；奔跑 ▸ She runs every morning. ② 经营 PHRASAL VERBS run out 用完"
        let entry = DictionaryDefinitionFormatter.entry(word: "run", definition: raw)

        #expect(entry.title == "run")
        #expect(entry.pronunciation == "/rʌn/")
        #expect(entry.lines.contains(where: { $0.kind == .sense && $0.marker == "①" }))
        #expect(entry.lines.contains(where: { $0.kind == .example && $0.value == "She runs every morning." }))
        #expect(entry.lines.contains(where: { $0.kind == .section && $0.text == "PHRASAL VERBS" }))
    }

    @Test
    func doesNotSplitInitialismsLikeUSAIntoSeparateLines() {
        let raw = "federal | /ˈfedərəl/ | ① 联邦的 ▸ The U. S. A. is a federal republic."
        let entry = DictionaryDefinitionFormatter.entry(word: "federal", definition: raw)
        let example = entry.lines.first(where: { $0.kind == .example })
        #expect(example?.value?.contains("U. S. A.") == true)
    }
}

struct GoogleTranslatorGuardrailTests {
    @Test
    func rejectsChineseTextWhosePercentEncodedQueryExceedsLimit() {
        let longChinese = String(repeating: "汉", count: 1000) // < 1800 字符，但 URL 编码后约 9000 字节
        #expect(throws: (any Error).self) {
            try GoogleTranslator.validateInputLength(longChinese)
        }
    }

    @Test
    func acceptsModerateTextWithinEncodedLimit() throws {
        try GoogleTranslator.validateInputLength("Hello world, 你好世界")
    }
}

struct SystemDictionaryTests {
    @Test
    func englishTranslationIsInsertedAfterDictionaryTitle() {
        let result = SystemDictionary.definition(
            "翻译\n这是将内容从一种语言转换成另一种语言。",
            addingEnglishTranslation: "translate; translation"
        )

        #expect(result == "翻译\n英文翻译：translate; translation\n这是将内容从一种语言转换成另一种语言。")
    }
}

@MainActor
@Suite(.serialized)
struct TranslationHistoryStoreTests {
    @Test
    func repeatedTranslationUpdatesExistingEntryAndPreservesFavorite() throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }

        let firstDate = Date(timeIntervalSince1970: 1_000)
        let updatedDate = Date(timeIntervalSince1970: 2_000)
        let firstID = fixture.store.record(
            sourceText: "hello",
            translatedText: "你好",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "llm",
            kind: .translation,
            at: firstDate
        )

        #expect(firstID != nil)
        fixture.store.toggleFavorite(id: try #require(firstID))

        let updatedID = fixture.store.record(
            sourceText: "hello",
            translatedText: "您好",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "llm",
            kind: .translation,
            at: updatedDate
        )

        #expect(updatedID == firstID)
        #expect(fixture.store.entries.count == 1)
        #expect(fixture.store.entries[0].translatedText == "您好")
        #expect(fixture.store.entries[0].createdAt == updatedDate)
        #expect(fixture.store.entries[0].isFavorite)
    }

    @Test
    func capacityLimitKeepsFavoritesAndPersistsEntries() throws {
        let fixture = try makeFixture(maxRecentItems: 1)
        defer { fixture.cleanup() }

        let favoriteID = fixture.store.record(
            sourceText: "favorite",
            translatedText: "收藏",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "google",
            kind: .translation,
            at: Date(timeIntervalSince1970: 1_000)
        )
        fixture.store.toggleFavorite(id: try #require(favoriteID))

        fixture.store.record(
            sourceText: "older",
            translatedText: "较旧",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "google",
            kind: .translation,
            at: Date(timeIntervalSince1970: 2_000)
        )
        fixture.store.record(
            sourceText: "newest",
            translatedText: "最新",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "google",
            kind: .translation,
            at: Date(timeIntervalSince1970: 3_000)
        )

        #expect(fixture.store.entries.count == 2)
        #expect(fixture.store.entries.contains(where: { $0.id == favoriteID && $0.isFavorite }))
        #expect(fixture.store.entries.contains(where: { $0.sourceText == "newest" }))
        #expect(!fixture.store.entries.contains(where: { $0.sourceText == "older" }))

        fixture.store.flush()
        let reloaded = TranslationHistoryStore(fileURL: fixture.fileURL, maxRecentItems: 1)
        #expect(reloaded.entries == fixture.store.entries)
    }

    @Test
    func paginationKeepsOnlyOneBoundedPageInMemory() throws {
        let fixture = try makeFixture(maxRecentItems: 20, pageSize: 2)
        defer { fixture.cleanup() }

        var ids: [UUID] = []
        for index in 0..<5 {
            let id = fixture.store.record(
                sourceText: "source-\(index)",
                translatedText: "translation-\(index)",
                sourceLanguage: "en",
                targetLanguage: "zh-CN",
                backend: "llm",
                kind: .translation,
                at: Date(timeIntervalSince1970: TimeInterval(index))
            )
            ids.append(try #require(id))
        }

        #expect(fixture.store.totalEntryCount == 5)
        #expect(fixture.store.filteredEntryCount == 5)
        #expect(fixture.store.entries.count == 2)
        #expect(fixture.store.pageCount == 3)
        let firstPageIDs = Set(fixture.store.entries.map(\.id))

        fixture.store.goToNextPage()
        #expect(fixture.store.currentPage == 1)
        #expect(fixture.store.entries.count == 2)
        #expect(firstPageIDs.isDisjoint(with: Set(fixture.store.entries.map(\.id))))

        fixture.store.goToNextPage()
        #expect(fixture.store.currentPage == 2)
        #expect(fixture.store.entries.count == 1)
        #expect(!fixture.store.canGoToNextPage)

        for id in ids {
            fixture.store.toggleFavorite(id: id)
        }
        fixture.store.updateQuery(searchText: "", favoritesOnly: true)
        #expect(fixture.store.favoriteEntryCount == 5)
        #expect(fixture.store.filteredEntryCount == 5)
        #expect(fixture.store.entries.count == 2)
        #expect(fixture.store.pageCount == 3)

        fixture.store.updateQuery(searchText: "英语", favoritesOnly: false)
        #expect(fixture.store.filteredEntryCount == 5)
        #expect(fixture.store.entries.count == 2)
        fixture.store.updateQuery(searchText: "source-3", favoritesOnly: false)
        #expect(fixture.store.filteredEntryCount == 1)
        #expect(fixture.store.entries.first?.sourceText == "source-3")

        fixture.store.updateQuery(searchText: "", favoritesOnly: false)
        fixture.store.deactivatePageLoading()
        #expect(fixture.store.entries.isEmpty)
        #expect(fixture.store.entry(id: ids[0]) != nil)
        fixture.store.record(
            sourceText: "source-5",
            translatedText: "translation-5",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "llm",
            kind: .translation
        )
        // 分页停用期间不再维护计数（历史窗口关闭时省掉每条记录 4 条 SQL），
        // 计数在重新激活时一次性刷新。
        #expect(fixture.store.entries.isEmpty)
        fixture.store.activatePageLoading()
        #expect(fixture.store.totalEntryCount == 6)
        #expect(fixture.store.entries.count == 2)
    }

    @Test
    func legacyJSONMigratesOnceAndIsPreservedAsBackup() throws {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AutoTranslatorHistoryMigrationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directoryURL) }

        let legacyURL = directoryURL.appendingPathComponent("history.json")
        let entries = (0..<3).map { index in
            TranslationHistoryEntry(
                id: UUID(),
                sourceText: "legacy-\(index)",
                translatedText: "旧记录-\(index)",
                sourceLanguage: "en",
                targetLanguage: "zh-CN",
                backend: "google",
                kind: .translation,
                createdAt: Date(timeIntervalSince1970: TimeInterval(index)),
                isFavorite: index == 0
            )
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        try encoder.encode(entries).write(to: legacyURL)

        let store = TranslationHistoryStore(fileURL: legacyURL, pageSize: 2)
        #expect(store.totalEntryCount == 3)
        #expect(store.favoriteEntryCount == 1)
        #expect(store.entries.count == 2)
        #expect(!FileManager.default.fileExists(atPath: legacyURL.path))
        #expect(FileManager.default.fileExists(
            atPath: legacyURL.appendingPathExtension("migrated-backup").path
        ))

        store.flush()
        let reloaded = TranslationHistoryStore(fileURL: legacyURL, pageSize: 2)
        #expect(reloaded.totalEntryCount == 3)
        #expect(reloaded.entries.count == 2)
        #expect(entries.allSatisfy { reloaded.entry(id: $0.id) != nil })
    }

    @Test
    func diskDatabaseFailureFallsBackToMemoryWithoutConsumingLegacyJSON() throws {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AutoTranslatorHistoryFallbackTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directoryURL) }

        let legacyURL = directoryURL.appendingPathComponent("history.json")
        let legacyEntry = TranslationHistoryEntry(
            id: UUID(),
            sourceText: "legacy",
            translatedText: "旧记录",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "google",
            kind: .translation,
            createdAt: Date(timeIntervalSince1970: 1_000),
            isFavorite: true
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        try encoder.encode([legacyEntry]).write(to: legacyURL)

        // 用同名目录占住 history.sqlite3 路径，迫使磁盘库打开失败。
        let databaseURL = directoryURL.appendingPathComponent("history.sqlite3")
        try FileManager.default.createDirectory(at: databaseURL, withIntermediateDirectories: true)

        let fallbackStore = TranslationHistoryStore(fileURL: legacyURL)
        #expect(!fallbackStore.isPersistent)
        // 回退会话不迁移：旧 JSON 原样保留、不得改名，否则磁盘库恢复后旧历史静默丢失。
        #expect(FileManager.default.fileExists(atPath: legacyURL.path))
        #expect(!FileManager.default.fileExists(
            atPath: legacyURL.appendingPathExtension("migrated-backup").path
        ))
        #expect(fallbackStore.totalEntryCount == 0)

        // 内存库在本会话内仍可正常读写。
        let sessionID = fallbackStore.record(
            sourceText: "session",
            translatedText: "本会话",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "google",
            kind: .translation
        )
        #expect(sessionID != nil)
        #expect(fallbackStore.totalEntryCount == 1)

        // 磁盘障碍消除后，下一次启动照常完成迁移，旧历史完整无缺。
        try FileManager.default.removeItem(at: databaseURL)
        let recoveredStore = TranslationHistoryStore(fileURL: legacyURL)
        #expect(recoveredStore.isPersistent)
        #expect(recoveredStore.totalEntryCount == 1)
        #expect(recoveredStore.entry(id: legacyEntry.id)?.isFavorite == true)
        #expect(FileManager.default.fileExists(
            atPath: legacyURL.appendingPathExtension("migrated-backup").path
        ))
    }

    @Test
    func exportReadsAllDatabaseRowsInsteadOfOnlyCurrentPage() throws {
        let fixture = try makeFixture(maxRecentItems: 20, pageSize: 2)
        defer { fixture.cleanup() }

        for index in 0..<5 {
            fixture.store.record(
                sourceText: "export-\(index)",
                translatedText: "导出-\(index)",
                sourceLanguage: "en",
                targetLanguage: "zh-CN",
                backend: "google",
                kind: .translation
            )
        }
        #expect(fixture.store.entries.count == 2)

        let exportURL = fixture.directoryURL.appendingPathComponent("all.json")
        let count = try fixture.store.exportEntries(favoritesOnly: false, to: exportURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let exported = try decoder.decode(
            [TranslationHistoryEntry].self,
            from: Data(contentsOf: exportURL)
        )
        #expect(count == 5)
        #expect(exported.count == 5)
    }

    @Test
    func clearingHistoryPreservesFavorites() throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }

        let favoriteID = fixture.store.record(
            sourceText: "keep",
            translatedText: "保留",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "llm",
            kind: .dictionary
        )
        fixture.store.toggleFavorite(id: try #require(favoriteID))
        fixture.store.record(
            sourceText: "remove",
            translatedText: "删除",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "llm",
            kind: .translation
        )

        fixture.store.clearNonFavorites()

        #expect(fixture.store.entries.count == 1)
        #expect(fixture.store.entries[0].id == favoriteID)
        #expect(fixture.store.entries[0].isFavorite)
    }

    @Test
    func exportingFavoritesWritesOnlyFavoriteEntries() throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        let favoriteID = fixture.store.record(
            sourceText: "keep",
            translatedText: "保留",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "llm",
            kind: .translation
        )
        fixture.store.toggleFavorite(id: try #require(favoriteID))
        fixture.store.record(
            sourceText: "skip",
            translatedText: "跳过",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "llm",
            kind: .translation
        )

        let exportURL = fixture.directoryURL.appendingPathComponent("favorites.json")
        let exportedCount = try fixture.store.exportEntries(favoritesOnly: true, to: exportURL)
        let data = try Data(contentsOf: exportURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let exportedEntries = try decoder.decode([TranslationHistoryEntry].self, from: data)

        #expect(exportedCount == 1)
        #expect(exportedEntries.count == 1)
        #expect(exportedEntries[0].id == favoriteID)
        #expect(exportedEntries[0].isFavorite)
    }

    @Test
    func importingMergesNewerEntriesAndPreservesFavorites() throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        let existingID = fixture.store.record(
            sourceText: "hello",
            translatedText: "你好",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "llm",
            kind: .translation,
            at: Date(timeIntervalSince1970: 1_000)
        )
        fixture.store.toggleFavorite(id: try #require(existingID))

        let importedEntries = [
            TranslationHistoryEntry(
                id: UUID(),
                sourceText: "hello",
                translatedText: "您好",
                sourceLanguage: "en",
                targetLanguage: "zh-CN",
                backend: "llm",
                kind: .translation,
                createdAt: Date(timeIntervalSince1970: 2_000),
                isFavorite: false
            ),
            TranslationHistoryEntry(
                id: UUID(),
                sourceText: "new",
                translatedText: "新增",
                sourceLanguage: "en",
                targetLanguage: "zh-CN",
                backend: "llm",
                kind: .dictionary,
                createdAt: Date(timeIntervalSince1970: 3_000),
                isFavorite: false
            ),
        ]
        let importURL = fixture.directoryURL.appendingPathComponent("import.json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        try encoder.encode(importedEntries).write(to: importURL)

        let result = try fixture.store.importEntries(from: importURL)

        #expect(result == TranslationHistoryImportResult(acceptedCount: 2, addedCount: 1, updatedCount: 1))
        #expect(fixture.store.entries.count == 2)
        let updatedEntry = try #require(fixture.store.entry(id: existingID))
        #expect(updatedEntry.translatedText == "您好")
        #expect(updatedEntry.isFavorite)
    }

    @Test
    func importingInvalidFileDoesNotChangeHistory() throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        fixture.store.record(
            sourceText: "keep",
            translatedText: "保留",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "llm",
            kind: .translation
        )
        let previousEntries = fixture.store.entries
        let importURL = fixture.directoryURL.appendingPathComponent("invalid.json")
        try Data("{}".utf8).write(to: importURL)

        do {
            _ = try fixture.store.importEntries(from: importURL)
            Issue.record("Expected an invalid import file to throw")
        } catch {
            #expect(error is TranslationHistoryTransferError)
        }
        #expect(fixture.store.entries == previousEntries)
    }

    @Test
    func exportingMarkdownWritesOnlyFavoritesAsReadableDocument() throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        let favoriteID = fixture.store.record(
            sourceText: "keep",
            translatedText: "保留",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "llm",
            kind: .translation
        )
        fixture.store.toggleFavorite(id: try #require(favoriteID))
        fixture.store.record(
            sourceText: "skip",
            translatedText: "跳过",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "llm",
            kind: .translation
        )

        let exportURL = fixture.directoryURL.appendingPathComponent("favorites.md")
        let exportedCount = try fixture.store.exportEntries(favoritesOnly: true, format: .markdown, to: exportURL)
        let text = try String(contentsOf: exportURL, encoding: .utf8)

        #expect(exportedCount == 1)
        #expect(text.contains("# AutoTranslator 翻译历史"))
        #expect(text.contains("> keep"))
        #expect(text.contains("> 保留"))
        #expect(!text.contains("skip"))
    }

    @Test
    func exportingPDFWritesValidPDFData() throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        fixture.store.record(
            sourceText: "hello",
            translatedText: "你好",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "llm",
            kind: .translation
        )

        let exportURL = fixture.directoryURL.appendingPathComponent("history.pdf")
        let exportedCount = try fixture.store.exportEntries(favoritesOnly: false, format: .pdf, to: exportURL)
        let data = try Data(contentsOf: exportURL)

        #expect(exportedCount == 1)
        #expect(!data.isEmpty)
        #expect(data.starts(with: Array("%PDF".utf8)))
    }

    @Test
    func autoSaveDisabledSkipsRecordingAndClearAllDeletesFavoritesToo() throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }

        let favID = fixture.store.record(
            sourceText: "hello",
            translatedText: "你好",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "llm",
            kind: .translation
        )
        fixture.store.toggleFavorite(id: try #require(favID))
        #expect(fixture.store.totalEntryCount == 1)

        fixture.store.isAutoSaveEnabled = false
        let skippedID = fixture.store.record(
            sourceText: "private",
            translatedText: "隐私",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "llm",
            kind: .translation
        )
        #expect(skippedID == nil)
        #expect(fixture.store.totalEntryCount == 1)

        fixture.store.clearAll()
        #expect(fixture.store.totalEntryCount == 0)
        #expect(fixture.store.favoriteEntryCount == 0)
    }

    @Test
    func asyncExportAndImportWorkOffMainThread() async throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }

        fixture.store.record(
            sourceText: "async",
            translatedText: "异步",
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "llm",
            kind: .translation
        )

        let jsonURL = fixture.directoryURL.appendingPathComponent("async.json")
        let count = try await fixture.store.exportEntriesAsync(
            favoritesOnly: false,
            format: .json,
            to: jsonURL
        )
        #expect(count == 1)

        fixture.store.clearAll()
        #expect(fixture.store.totalEntryCount == 0)

        let result = try await fixture.store.importEntriesAsync(from: jsonURL)
        #expect(result.acceptedCount == 1)
        #expect(result.addedCount == 1)
        #expect(fixture.store.totalEntryCount == 1)
    }

    private func makeFixture(maxRecentItems: Int = 500, pageSize: Int = 100) throws -> HistoryStoreFixture {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AutoTranslatorHistoryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let fileURL = directoryURL.appendingPathComponent("history.json")
        return HistoryStoreFixture(
            store: TranslationHistoryStore(
                fileURL: fileURL,
                maxRecentItems: maxRecentItems,
                pageSize: pageSize
            ),
            fileURL: fileURL,
            directoryURL: directoryURL
        )
    }
}

@MainActor
private struct HistoryStoreFixture {
    let store: TranslationHistoryStore
    let fileURL: URL
    let directoryURL: URL

    func cleanup() {
        // 历史写入是后台异步的；先同步落盘，避免去抖写入在目录被删后重建临时目录。
        store.flush()
        try? FileManager.default.removeItem(at: directoryURL)
    }
}

@MainActor
struct HistoryExportRendererTests {
    private func makeEntry(
        source: String = "hello",
        translated: String = "你好",
        kind: TranslationHistoryKind = .translation,
        favorite: Bool = false
    ) -> TranslationHistoryEntry {
        TranslationHistoryEntry(
            id: UUID(),
            sourceText: source,
            translatedText: translated,
            sourceLanguage: "en",
            targetLanguage: "zh-CN",
            backend: "llm",
            kind: kind,
            createdAt: Date(timeIntervalSince1970: 1_750_000_000),
            isFavorite: favorite
        )
    }

    @Test
    func markdownEscapesStructuralCharactersAndUsesDictionaryWording() {
        let entry = makeEntry(
            source: "**bold** [link](x) `code`",
            translated: "第一行\n第二行",
            kind: .dictionary
        )
        let markdown = HistoryExportRenderer.markdown(for: [entry])

        #expect(markdown.contains("共 1 条记录"))
        #expect(markdown.contains("**释义**")) // 词典条目的译文块标题
        #expect(markdown.contains(#"> \*\*bold\*\* \[link\](x) \`code\`"#))
        #expect(markdown.contains("> 第一行\n> 第二行")) // 多行文本逐行加引用前缀
    }

    @Test
    func htmlEscapesMarkupAndMarksFavorites() {
        let entry = makeEntry(
            source: "<script>alert('x & y')</script>",
            translated: "安全",
            favorite: true
        )
        let html = HistoryExportRenderer.html(for: [entry])

        #expect(html.contains("<meta charset=\"utf-8\">"))
        #expect(!html.contains("<script>"))
        #expect(html.contains("&lt;script&gt;alert(&#39;x &amp; y&#39;)&lt;/script&gt;"))
        #expect(html.contains("安全"))
        #expect(html.contains("译文"))
        #expect(html.contains("⭐️ 收藏"))
    }
}

struct LRUCacheTests {
    @Test
    func capacityEvictsLeastRecentlyUsed() {
        let cache = LRUCache<String, Int>(capacity: 2)
        cache.setValue(1, forKey: "a")
        cache.setValue(2, forKey: "b")
        #expect(cache.value(forKey: "a") == 1) // a 变为最近使用
        cache.setValue(3, forKey: "c")

        #expect(cache.value(forKey: "b") == nil)
        #expect(cache.value(forKey: "a") == 1)
        #expect(cache.value(forKey: "c") == 3)
    }

    @Test
    func totalCostLimitEvictsUntilUnderLimit() {
        let cache = LRUCache<String, Int>(capacity: 10, totalCostLimit: 100)
        cache.setValue(1, forKey: "a", cost: 40)
        cache.setValue(2, forKey: "b", cost: 40)
        cache.setValue(3, forKey: "c", cost: 40) // 总成本 120 > 100，应淘汰最久未用的 a

        #expect(cache.value(forKey: "a") == nil)
        #expect(cache.value(forKey: "b") == 2)
        #expect(cache.value(forKey: "c") == 3)
    }

    @Test
    func totalCostLimitKeepsMostRecentEntryEvenIfOversized() {
        let cache = LRUCache<String, Int>(capacity: 10, totalCostLimit: 50)
        cache.setValue(1, forKey: "a", cost: 10)
        cache.setValue(2, forKey: "huge", cost: 999) // 超限也至少保留最近一条

        #expect(cache.value(forKey: "a") == nil)
        #expect(cache.value(forKey: "huge") == 2)
    }

    @Test
    func updatingExistingKeyReplacesCost() {
        let cache = LRUCache<String, Int>(capacity: 10, totalCostLimit: 100)
        cache.setValue(1, forKey: "a", cost: 90)
        cache.setValue(2, forKey: "a", cost: 10) // 旧成本应被替换而非累加
        cache.setValue(3, forKey: "b", cost: 80)

        #expect(cache.value(forKey: "a") == 2)
        #expect(cache.value(forKey: "b") == 3)
    }

    @Test
    func removeValueDropsEntryAndReclaimsCost() {
        let cache = LRUCache<String, Int>(capacity: 10, totalCostLimit: 100)
        cache.setValue(1, forKey: "a", cost: 60)
        cache.setValue(2, forKey: "b", cost: 30)
        #expect(cache.removeValue(forKey: "a") == 1)
        #expect(cache.value(forKey: "a") == nil)
        cache.setValue(3, forKey: "c", cost: 60)
        // 删除 a 后剩余总成本 30 + 60 = 90 <= 100，b 不应被淘汰。
        #expect(cache.value(forKey: "b") == 2)
        #expect(cache.value(forKey: "c") == 3)
    }
}

/// 全部使用唯一命名的私有 pasteboard，绝不触碰 NSPasteboard.general。
@MainActor
struct TextSelectorPasteboardTests {
    private func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("AutoTranslatorTests.\(UUID().uuidString)"))
    }

    @Test
    func restorePutsOriginalDataOnFirstItemWithTransientMarker() throws {
        let selector = TextSelector()
        let pb = makePasteboard()
        defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.setString("原始内容", forType: .string)

        let snapshot = try #require(selector.capturePasteboardSnapshot(pb))
        pb.clearContents()
        pb.setString("划词临时内容", forType: .string)
        selector.restorePasteboardSnapshot(snapshot, to: pb)

        // 回归：旧实现 declareTypes+writeObjects 会产生声明 .string 却无数据的 item 0，
        // 按「第一个含该类型的 item」读取的程序会拿到空剪贴板。
        let firstItem = try #require(pb.pasteboardItems?.first)
        #expect(firstItem.string(forType: .string) == "原始内容")
        #expect(firstItem.types.map(\.rawValue).contains("org.nspasteboard.TransientType"))
        #expect(pb.string(forType: .string) == "原始内容")
    }

    @Test
    func restorePreservesMultipleItemsInOrder() throws {
        let selector = TextSelector()
        let pb = makePasteboard()
        defer { pb.releaseGlobally() }
        pb.clearContents()
        let first = NSPasteboardItem()
        first.setString("第一项", forType: .string)
        let second = NSPasteboardItem()
        second.setString("第二项", forType: .string)
        pb.writeObjects([first, second])

        let snapshot = try #require(selector.capturePasteboardSnapshot(pb))
        pb.clearContents()
        selector.restorePasteboardSnapshot(snapshot, to: pb)

        let strings = (pb.pasteboardItems ?? []).map { $0.string(forType: .string) }
        #expect(strings == ["第一项", "第二项"])
    }

    @Test
    func emptySnapshotRestoreLeavesPasteboardUntouched() {
        let selector = TextSelector()
        let pb = makePasteboard()
        defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.setString("不能被清掉", forType: .string)
        let countBefore = pb.changeCount

        // Deny 场景防线：读取被拒时快照为空，恢复决不能清空用户剪贴板。
        let emptySnapshot = TextSelector.PasteboardSnapshot(
            items: [],
            fallbackString: nil,
            hadContents: false
        )
        selector.restorePasteboardSnapshot(emptySnapshot, to: pb)

        #expect(pb.changeCount == countBefore)
        #expect(pb.string(forType: .string) == "不能被清掉")
    }

    @Test
    func oversizedPasteboardAbortsSnapshot() {
        let selector = TextSelector(maxSnapshotBytes: 8)
        let pb = makePasteboard()
        defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.setString("0123456789ABCDEF", forType: .string) // 16 字节 > 8 字节预算

        #expect(selector.capturePasteboardSnapshot(pb) == nil)
    }

    @Test
    func concealedAndPromiseTypesBlockClipboardFallback() {
        let concealed = makePasteboard()
        defer { concealed.releaseGlobally() }
        concealed.clearContents()
        let secretItem = NSPasteboardItem()
        secretItem.setString("secret", forType: .string)
        secretItem.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        concealed.writeObjects([secretItem])
        #expect(TextSelector.pasteboardHoldsUnrestorableContent(concealed))

        let promise = makePasteboard()
        defer { promise.releaseGlobally() }
        promise.clearContents()
        let promiseItem = NSPasteboardItem()
        promiseItem.setData(Data(), forType: NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-url"))
        promise.writeObjects([promiseItem])
        #expect(TextSelector.pasteboardHoldsUnrestorableContent(promise))

        let plain = makePasteboard()
        defer { plain.releaseGlobally() }
        plain.clearContents()
        plain.setString("普通文本", forType: .string)
        #expect(!TextSelector.pasteboardHoldsUnrestorableContent(plain))
    }
}

@MainActor
struct FloatingWindowViewModelTests {
    @Test
    func awaitingPlaceholderPreventsCopyingLoadingText() {
        let model = FloatingWindowViewModel()
        model.state = .loading
        model.destText = "正在翻译..."
        #expect(model.isAwaitingTranslation)
        #expect(!model.canCopyDest)

        model.destText = "流式译文"
        #expect(!model.isAwaitingTranslation)
        #expect(model.canCopyDest)
    }

    @Test
    func dictionaryCopyableTextUsesFormattedMeasurementText() {
        let model = FloatingWindowViewModel()
        model.presentation = .systemDictionary
        model.sourceText = "concise"
        model.destText = "concise | /kənˈsaɪs/ | ① 简明的"
        model.state = .done

        #expect(model.isDictionaryResult)
        #expect(!model.copyableDestText.contains(" | "))
        #expect(model.copyableDestText.contains("concise"))
        #expect(model.copyableDestText.contains("/kənˈsaɪs/"))
        #expect(model.copyableDestText.contains("① 简明的"))
    }

    @Test
    func sourceVisibleLineCountStaysWithinBounds() {
        let model = FloatingWindowViewModel()
        model.sourceCardHeight = SOURCE_CARD_MIN_HEIGHT
        #expect(model.sourceVisibleLineCount == model.minSourceLineCount)

        model.sourceCardHeight = SRC_MAX_CARD_HEIGHT
        #expect(model.sourceVisibleLineCount == model.maxSourceLineCount)
    }

    @Test
    func availableBackendsMatchesPlatformCapabilities() {
        let model = FloatingWindowViewModel()
        let ids = model.availableBackends.map(\.id)
        #expect(ids.contains(TranslationBackend.llm))
        #expect(ids.contains(TranslationBackend.google))
        #expect(ids.contains(TranslationBackend.apple) == TranslationBackend.isAppleAvailable)
    }
}

struct SpeechServiceTests {
    @Test
    func normalizesDeepSeekTTSEndpoints() {
        #expect(SpeechService.normalizeEndpoint("") == "https://api.deepseek.com/v1/tools/tts")
        #expect(SpeechService.normalizeEndpoint("https://api.deepseek.com") == "https://api.deepseek.com/v1/tools/tts")
        #expect(SpeechService.normalizeEndpoint("https://api.deepseek.com/v1/") == "https://api.deepseek.com/v1/tools/tts")
        #expect(SpeechService.normalizeEndpoint("https://api.deepseek.com/v1/tools/tts") == "https://api.deepseek.com/v1/tools/tts")
        #expect(SpeechService.normalizeEndpoint("https://proxy.example.com/v1") == "https://proxy.example.com/v1/tools/tts")
        #expect(SpeechService.normalizeEndpoint("https://proxy.example.com/custom/tts") == "https://proxy.example.com/custom/tts")
    }

    @Test
    func clearsLegacyDashScopeAndMiniMaxDefaults() {
        #expect(SpeechService.normalizedStoredVoice("longanyang") == "")
        #expect(SpeechService.normalizedStoredVoice("male-qn-qingse") == "")
        #expect(SpeechService.normalizedStoredVoice("stella") == "stella")
        #expect(SpeechService.normalizedStoredVoice("tide") == "tide")

        #expect(SpeechService.normalizedStoredModel("cosyvoice-v3-flash") == "")
        #expect(SpeechService.normalizedStoredModel("MiniMax/speech-2.8-turbo") == "")

        #expect(SpeechService.normalizedStoredEndpoint("https://dashscope.aliyuncs.com/api/v1/services/audio/tts/SpeechSynthesizer") == "")
        #expect(SpeechService.normalizedStoredEndpoint("https://example.com/api/v1/services/aigc/multimodal-generation/generation") == "")
        #expect(SpeechService.normalizedStoredEndpoint("https://api.deepseek.com/v1/tools/tts") == "https://api.deepseek.com/v1/tools/tts")
    }

    @Test
    func buildsDeepSeekTTSRequestWithVoiceAndNoModel() throws {
        let endpoint = try #require(URL(string: "https://api.deepseek.com/v1/tools/tts"))
        let request = try SpeechService.speechRequest(
            input: "Hello DeepSeek",
            apiKey: "sk-test-tts",
            endpoint: endpoint,
            voice: "tide",
            format: "wav"
        )

        #expect(request.httpMethod == "POST")
        #expect(request.url == endpoint)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test-tts")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")

        let bodyData = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        #expect(json["text"] as? String == "Hello DeepSeek")
        #expect(json["voice_id"] as? String == "tide")
        #expect(json["format"] as? String == "wav")
        #expect(json["filter_markdown"] as? Bool == true)
        #expect(json["model"] == nil)
    }

    @Test
    func cacheKeyDistinguishesVoiceFormatAndEndpoint() {
        let stella = SpeechService.audioCacheKey(
            endpoint: "https://api.deepseek.com/v1/tools/tts",
            voice: "stella",
            format: "wav",
            input: "hello"
        )
        let tide = SpeechService.audioCacheKey(
            endpoint: "https://api.deepseek.com/v1/tools/tts",
            voice: "tide",
            format: "wav",
            input: "hello"
        )
        let pcm = SpeechService.audioCacheKey(
            endpoint: "https://api.deepseek.com/v1/tools/tts",
            voice: "stella",
            format: "pcm",
            input: "hello"
        )
        #expect(stella != tide)
        #expect(stella != pcm)
    }

    @Test
    func splitsLongChineseInputByWeightedBilledCharacters() {
        let sentence = String(repeating: "汉", count: 1200) + "。"
        let longText = sentence + sentence // 2402 chars, 4802 billed chars (> 3500)
        let segments = SpeechService.splitIntoSpeechSegments(longText)

        #expect(segments.count == 2)
        #expect(segments.allSatisfy { SpeechService.billedCharCount($0) <= 3500 })
        #expect(SpeechService.splitIntoSpeechSegments("你好，世界。") == ["你好，世界。"])
    }

    @Test
    func streamingWAVParserHandlesSplitHeadersAndStreamingDataSizes() throws {
        var wavHeader = Data()
        wavHeader.append(contentsOf: "RIFF".utf8)
        wavHeader.append(contentsOf: [0xff, 0xff, 0xff, 0xff]) // streaming unknown RIFF size
        wavHeader.append(contentsOf: "WAVE".utf8)
        wavHeader.append(contentsOf: "fmt ".utf8)
        wavHeader.append(contentsOf: [16, 0, 0, 0]) // fmt size = 16
        wavHeader.append(contentsOf: [1, 0]) // PCM = 1
        wavHeader.append(contentsOf: [1, 0]) // mono = 1
        wavHeader.append(contentsOf: [0xc0, 0x5d, 0x00, 0x00]) // 24000 Hz
        wavHeader.append(contentsOf: [0x80, 0xbb, 0x00, 0x00]) // byte rate 48000
        wavHeader.append(contentsOf: [2, 0]) // blockAlign = 2
        wavHeader.append(contentsOf: [16, 0]) // bitsPerSample = 16
        wavHeader.append(contentsOf: "LIST".utf8)
        wavHeader.append(contentsOf: [4, 0, 0, 0]) // 4-byte metadata chunk
        wavHeader.append(contentsOf: [1, 2, 3, 4])
        wavHeader.append(contentsOf: "data".utf8)
        wavHeader.append(contentsOf: [0x00, 0x00, 0x00, 0x00]) // streaming unknown data size = 0

        let pcmSamples = Data([0x01, 0x00, 0x02, 0x00])

        var parser = SpeechService.StreamingWAVParser()
        var buffer = Data(wavHeader.prefix(20))
        #expect(try parser.consumeHeader(from: &buffer) == nil)

        buffer.append(wavHeader.dropFirst(20))
        buffer.append(pcmSamples)
        let format = try #require(try parser.consumeHeader(from: &buffer))
        #expect(format == SpeechService.PCMStreamFormat(
            sampleRate: 24000,
            channels: 1,
            bitsPerSample: 16,
            blockAlign: 2
        ))
        #expect(buffer == pcmSamples)
    }

    @Test
    func availableVoicesIncludeStellaAndTide() {
        let ids = SpeechService.availableVoices.map(\.id)
        #expect(ids == ["stella", "tide"])
        #expect(SpeechService.defaultVoice == "stella")
    }

    @Test
    func systemVoiceLanguageResolvesExplicitHintsAndAutoDetection() {
        #expect(SpeechService.systemVoiceLanguage(for: "anything", languageHint: "zh-TW") == "zh-TW")
        #expect(SpeechService.systemVoiceLanguage(for: "anything", languageHint: "ja") == "ja-JP")
        #expect(SpeechService.systemVoiceLanguage(for: "anything", languageHint: "es") == "es-ES")
        #expect(SpeechService.systemVoiceLanguage(for: "你好世界", languageHint: "auto") == "zh-CN")
        #expect(SpeechService.systemVoiceLanguage(for: "こんにちは", languageHint: "auto") == "ja-JP")
        #expect(SpeechService.systemVoiceLanguage(for: "Hello world", languageHint: "auto") == "en-US")
    }
}
