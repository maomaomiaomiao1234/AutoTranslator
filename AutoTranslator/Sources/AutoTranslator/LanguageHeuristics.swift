import Foundation
import NaturalLanguage

enum LanguageHeuristics {
    /// 是否包含汉字（CJK 统一表意文字）。日文中的汉字也会命中，不能单独用来判断语言。
    nonisolated static func containsChinese(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: isHanScalar)
    }

    /// 文本是否更可能是中文，而不是同样含有汉字的日文、韩文或以英文为主的混排句。
    nonisolated static func isLikelyChinese(_ text: String) -> Bool {
        var hanCount = 0
        var latinCount = 0
        for scalar in text.unicodeScalars {
            if isHanScalar(scalar) {
                hanCount += 1
            } else if isLatinLetterScalar(scalar) {
                latinCount += 1
            }
        }
        guard hanCount > 0 else { return false }
        guard !containsJapaneseKana(text), !containsHangul(text) else { return false }

        // 英文长句中夹带少量汉字（如 "See 笔记 for details"）仍应视为英文，
        // 保持目标语言为中文，而不是切去翻译成英文。
        if latinCount > 0 {
            let hasEnoughHanWeight = hanCount * 2 >= latinCount
            let hasSignificantHanShare = hanCount >= 4 && hanCount * 5 >= hanCount + latinCount
            guard hasEnoughHanWeight || hasSignificantHanShare else {
                return false
            }
        }

        // 纯汉字文本可能是日文词条（如「東京駅」「経済」），用 NLLanguageRecognizer 仲裁。
        if isLikelyJapaneseKanjiOnly(text) {
            return false
        }

        return true
    }

    nonisolated static func effectiveTargetLanguage(sourceLanguage: String,
                                                    configuredTargetLanguage: String,
                                                    text: String) -> String {
        guard sourceLanguage == Languages.defaultSourceCode,
              configuredTargetLanguage == Languages.defaultTargetCode,
              isLikelyChinese(text) else {
            return configuredTargetLanguage
        }
        return "en"
    }

    /// 中文词条在系统词典命中后还需要补充英译，因此词典模式固定以英语为目标语言。
    nonisolated static func effectiveDictionaryTargetLanguage(sourceLanguage: String,
                                                              configuredTargetLanguage: String,
                                                              word: String) -> String {
        if isLikelyChinese(word) {
            return "en"
        }
        return effectiveTargetLanguage(
            sourceLanguage: sourceLanguage,
            configuredTargetLanguage: configuredTargetLanguage,
            text: word
        )
    }

    /// 中文和日文假名都没有天然的空格分词，不能仅凭“无空格”判定为单词。
    /// 只有系统词典确认存在完整词条时才使用词典模式；拉丁文字仍沿用单词规则。
    nonisolated static func shouldUseDictionaryMode(for word: String,
                                                    systemDefinitionAvailable: Bool) -> Bool {
        if containsChinese(word) || containsJapaneseKana(word) {
            return systemDefinitionAvailable
        }
        return true
    }

    nonisolated private static func isHanScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF,
             0x4E00...0x9FFF,
             0xF900...0xFAFF,
             0x20000...0x2A6DF,
             0x2A700...0x2B73F,
             0x2B740...0x2B81F,
             0x2B820...0x2CEAF,
             0x30000...0x3134F:
            return true
        default:
            return false
        }
    }

    nonisolated private static func isLatinLetterScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0041...0x005A,
             0x0061...0x007A,
             0x00C0...0x00D6,
             0x00D8...0x00F6,
             0x00F8...0x024F:
            return true
        default:
            return false
        }
    }

    /// 检测日文平假名/片假名字母，排除常在中文译名中出现的片假名中点（・/･）与双连字符（゠）。
    nonisolated static func containsJapaneseKana(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3041...0x3096,   // Hiragana letters
                 0x309D...0x309F,   // Hiragana iteration marks & digraph
                 0x30A1...0x30FA,   // Katakana letters (excludes 0x30A0 ゠ & 0x30FB ・)
                 0x30FC...0x30FF,   // Katakana prolonged sound & iteration marks
                 0x31F0...0x31FF,   // Katakana Phonetic Extensions
                 0xFF66...0xFF9F,   // Halfwidth Katakana (excludes 0xFF65 ･)
                 0x1AFF0...0x1AFFF, // Kana Extended-B
                 0x1B000...0x1B0FF, // Kana Supplement
                 0x1B100...0x1B12F, // Kana Extended-A
                 0x1B130...0x1B16F: // Small Kana Extension
                return true
            default:
                return false
            }
        }
    }

    nonisolated private static func containsHangul(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x1100...0x11FF,
                 0x3130...0x318F,
                 0xA960...0xA97F,
                 0xAC00...0xD7AF,
                 0xD7B0...0xD7FF:
                return true
            default:
                return false
            }
        }
    }

    /// 仅在日语新字体/国字中使用的字符（简体中文与繁体中文均不使用这些字形），
    /// 用于在短词（如「東京駅」「経済」）上弥补统计语言模型的置信度不足。
    nonisolated private static let japaneseExclusiveKanji: Set<Unicode.Scalar> = [
        "駅", "経", "済", "変", "辺", "団", "価", "桜", "沢", "渋",
        "払", "戻", "枠", "込", "働", "辻", "峠", "匂", "転", "伝",
        "仏", "仮", "検", "験", "権", "観", "歓", "勧", "広", "庁",
        "応", "栄", "営", "絵", "壊", "懐", "拡", "覚", "楽", "気",
        "帰", "駆", "軽", "継", "鶏", "県", "剣", "児", "鉱", "斎",
        "剤", "雑", "賛", "歯", "実", "釈", "従", "獣", "縦", "処",
        "焼", "証", "奨", "浄", "畳", "譲", "醸", "図", "斉", "摂",
        "専", "戦", "繊", "銭", "総", "騒", "臓", "対", "帯", "滝",
        "択", "単", "弾", "遅", "聴", "鉄", "闘", "読", "悩", "脳",
        "廃", "売", "発", "髪", "浜", "満", "麺", "訳", "薬", "揺",
        "様", "頼", "覧", "両", "猟", "緑", "涙", "塁", "霊", "齢",
        "暦", "歴", "錬", "労", "録",
    ]

    /// 对不含假名的纯汉字文本，结合日语独用新字体/国字与 NLLanguageRecognizer 仲裁是否为日文。
    nonisolated private static func isLikelyJapaneseKanjiOnly(_ text: String) -> Bool {
        if text.unicodeScalars.contains(where: { japaneseExclusiveKanji.contains($0) }) {
            return true
        }

        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.simplifiedChinese, .traditionalChinese, .japanese]
        recognizer.processString(text)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 3)
        let jaScore = hypotheses[.japanese] ?? 0
        let zhScore = max(hypotheses[.simplifiedChinese] ?? 0, hypotheses[.traditionalChinese] ?? 0)
        return recognizer.dominantLanguage == .japanese && jaScore >= 0.65 && jaScore > zhScore
    }
}
