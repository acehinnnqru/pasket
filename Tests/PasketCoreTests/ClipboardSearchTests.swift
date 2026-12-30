import Foundation
import Testing
@testable import PasketCore

struct ClipboardSearchTests {
    @Test(arguments: [
        ("hello world", "prefix HELLO WORLD suffix", true),
        ("hello world", "world before hello", true),
        (" hello\t\nworld ", "world before hello", true),
        ("hello missing", "hello world", false),
        ("hlo world", "hello world", true),
        ("hlo", "hello", true),
        ("abc", "axxxbxxxc", false),
        ("abc", "axxxxbxc", false),
        ("abc", "axbxxxxc", false),
        ("abc", "abxxbxxc", false),
        ("abc", "axxxxabxc", true),
        ("aab", "ab", false),
        ("abc", "cba", false),
        ("cafe", "CAFÉ", true),
        ("cfe", "CAFE\u{301}", true),
        ("中搜", "中文搜索", true),
        ("中索", "中甲乙丙丁索", false),
        ("a👩‍💻b", "A👨‍👩‍👧‍👦👩‍💻xB", true),
        ("ab", "a👨‍👩‍👧‍👦👨‍👩‍👧‍👦👨‍👩‍👧‍👦b", true),
        ("ab", "a👨‍👩‍👧‍👦👨‍👩‍👧‍👦👨‍👩‍👧‍👦👨‍👩‍👧‍👦b", true),
        ("%_", "literal %_ suffix", true),
        ("%_", "ordinary text", false),
        ("a*b", "ab", false),
        ("a\0b", "prefix a\0b", true),
        ("ab", "a\0b", true),
        ("hello hello", "hello", true),
        ("\t\n ", "anything", true)
    ])
    func matchesKeywordsAndBoundedSubsequences(query: String, text: String, expected: Bool) {
        #expect((ClipboardSearch(query).rank(fields: [text]) > 0) == expected)
    }

    @Test(arguments: ["**LOKI_PHRASE**", "LOKI-PHRASE", "Loki Phrase", "lokiPhrase", "LokiPhrase", "loki_extra_phrase"])
    func recognizesWordInitialsAcrossSeparatorsAndCaseBoundaries(text: String) {
        #expect(ClipboardSearch("lp").rank(fields: [text]) == 1)
    }

    @Test func ranksLiteralThenInitialsThenSubsequencesByTheirSmallestTotalGap() {
        let search = ClipboardSearch("lp")
        let literal = search.rank(fields: ["help"])
        let initials = search.rank(fields: ["**LOKI_PHRASE**"])
        let tight = search.rank(fields: ["lxp"])
        let wide = search.rank(fields: ["lxxp"])
        #expect(literal > initials)
        #expect(initials > tight)
        #expect(tight > wide)
        #expect(wide > search.rank(fields: ["l" + String(repeating: "x", count: 2_000) + "p"]))
        #expect(search.rank(fields: ["l" + String(repeating: "x", count: 2_000) + "p"]) == 0)
        #expect(search.rank(fields: ["lxxxxpxlxp"]) == tight)
        #expect(search.rank(fields: ["lxxxxp", "lxp"]) == tight)
        #expect(search.rank(fields: ["lxp", "LOKI_PHRASE"]) == initials)
        #expect(search.rank(fields: ["loki"]) == 0)
        #expect(ClipboardSearch("xp").rank(fields: ["XMLParser"]) == 1)
    }

    @Test func comparesTotalGapsAcrossKeywordsAndCountsUnicodeCharacters() {
        let search = ClipboardSearch("lp rz")
        #expect(search.rank(fields: ["lxp rxxz"]) > search.rank(fields: ["lxxxp rxxz"]))
        #expect(search.rank(fields: ["LOKI_PHRASE rxxz"]) < search.rank(fields: ["LOKI_PHRASE RIVER_ZONE"]))
        let emojiSearch = ClipboardSearch("a👩‍💻b")
        #expect(emojiSearch.rank(fields: ["a👨‍👩‍👧‍👦👩‍💻xb"]) == emojiSearch.rank(fields: ["ax👩‍💻xb"]))
        #expect(ClipboardSearch("abc").rank(fields: ["axbxxxxcxxaxbc"]) == ClipboardSearch("abc").rank(fields: ["axbc"]))
        #expect(ClipboardSearch("aab").rank(fields: ["axaxxb"]) > 0)
    }

    @Test func keywordsCanMatchDifferentFieldsButSubsequencesCannotCrossFields() {
        #expect(ClipboardSearch("report safari").rank(fields: ["Quarterly report", "Safari"]) == 2)
        #expect(ClipboardSearch("rpt safari").rank(fields: ["report", "Safari"]) > 0)
        #expect(ClipboardSearch("abc").rank(fields: ["ab", "c"]) == 0)
        #expect(ClipboardSearch("report missing").rank(fields: ["report", "Safari"]) == 0)
    }

    @Test func levelsOnlyAdmitTheirOwnOrStrongerMatches() {
        #expect(ClipboardSearch("lp", level: .literal).rank(fields: ["help"]) == 3)
        #expect(ClipboardSearch("lp", level: .literal).rank(fields: ["Loki Phrase"]) == 0)
        #expect(ClipboardSearch("lp", level: .initials).rank(fields: ["Loki Phrase"]) == 1)
        #expect(ClipboardSearch("lp", level: .initials).rank(fields: ["lxp"]) == 0)
        #expect(ClipboardSearch("lp", level: .fuzzy).rank(fields: ["lxp"]) > 0)
    }

    @Test func matchesStayWithinLinesForEveryKindOfField() {
        for separator in ["\n", "\r", "\r\n", "\u{2028}", "\u{2029}"] {
            #expect(ClipboardSearch("abc").rank(fields: ["ab" + separator + "c"]) == 0)
            #expect(ClipboardSearch("lp").rank(fields: ["Loki" + separator + "Phrase"]) == 0)
            #expect(ClipboardSearch("hello world").rank(fields: ["hello" + separator + "world"]) == 2)
        }
        let names = ["01-clipboard-history.png", "02-search.png", "03-image-preview.png",
                     "04-keyboard-shortcuts.png", "05-appearance.png"]
        let body = names.map { "/Example/pasket/" + $0 }.joined(separator: "\n")
        #expect(ClipboardSearch("sk-internal").rank(fields: [body]) == 0)
    }

    @Test func rejectsSparseInitialsAndLargeIndividualGaps() {
        #expect(ClipboardSearch("lp").rank(fields: ["L" + String(repeating: "x", count: 100) + " Phrase"]) == 0)
        #expect(ClipboardSearch("abcde").rank(fields: ["abxxxxcde"]) == 0)
        #expect(ClipboardSearch("abc").rank(fields: ["axxbxc"]) > 0)
        #expect(ClipboardSearch("abc").rank(fields: ["axxbxxc"]) == 0)
        #expect(ClipboardSearch("abc").rank(fields: ["axbxxabxc"]) > 0)
    }

    @Test func literalMatchesInLaterFieldsOutrankEarlierFuzzyMatches() {
        #expect(ClipboardSearch("hlo").rank(fields: ["hello", "hlo"]) == 3)
        #expect(ClipboardSearch("hlo world").rank(fields: ["hello world", "world hlo"]) == 2)
    }

    @Test func aLiteralTitleHitSkipsTheRemainingColumns() {
        for query in ["note", "Project note"] {
            let matcher = ClipboardSearch.Matcher(ClipboardSearch(query, level: .literal))
            var reads: [Int] = []
            let rank = matcher.rank(fieldCount: 4, field: { index in
                reads.append(index)
                return index == 0 ? "Project note 10" : ""
            }, imageText: { Issue.record("Unexpected OCR read"); return "" })
            #expect(rank == 3)
            #expect(reads == [0])
        }
    }

    @Test func lazyLiteralMatchesKeepLineBoundariesKeywordRanksAndOCR() {
        let cases = ["note", "note note", "note project", "note\nproject", "café", "发布清单", "ab", "a\0b", "👩‍💻"]
        let titles = ["", "Project note 14", "a\rb", "a\0b", "a\u{2028}b", "NOTE", "发布", "ＣＡＦＥ", "note\r\nproject"]
        let bodies = ["", "发布\n清单", "prefix\u{0085}发布清单", "CAFE\u{301}", "👩‍💻", "note\nproject", "a\nb"]
        for query in cases {
            let search = ClipboardSearch(query, level: .literal)
            let matcher = ClipboardSearch.Matcher(search)
            for title in titles {
                for body in bodies {
                    let fields = [title, body, "Demo", "example.project"]
                    for ocr in ["", "OCR \(query)"] {
                        #expect(matcher.rank(fields: fields, imageText: ocr) == search.rank(fields: fields, imageText: ocr))
                    }
                }
            }
        }
    }

    @Test func repeatedMissesDoNotHideOtherLinesOrNewImageText() {
        let matcher = ClipboardSearch.Matcher(ClipboardSearch("lp"))
        let metadata = ["Terminal", "example.shell"]
        #expect(matcher.rank(fields: metadata + ["Loki\nPhrase"]) == 0)
        #expect(matcher.rank(fields: metadata + ["Loki\nlxp"]) == 1.0 / 3)
        #expect(matcher.rank(fields: metadata + ["Loki\nLoki Phrase"]) == 1)
        #expect(matcher.rank(fields: metadata, imageText: "Loki Phrase") == 0)
        #expect(matcher.rank(fields: metadata, imageText: "help") == 3)
        #expect(matcher.rank(fields: metadata + ["help"]) == 3)
    }

    @Test func aMultiKeywordMissCannotExcludeAnIndividuallyMatchingLine() {
        let matcher = ClipboardSearch.Matcher(ClipboardSearch("lp rz"))
        #expect(matcher.rank(fields: ["Loki Phrase", "Terminal"]) == 0)
        #expect(matcher.rank(fields: ["Loki Phrase", "River Zone"]) == 1)
        #expect(matcher.rank(fields: ["Loki Phrase", "rxz"]) == 1.0 / 3)
    }

    @Test func orderedByteCheckPreservesFoldedAndRepeatedCharacters() {
        #expect(ClipboardSearch("ｌｐ").rank(fields: ["Loki Phrase"]) == 1)
        #expect(ClipboardSearch("ec").rank(fields: ["Étage Central"]) == 1)
        #expect(ClipboardSearch("aab").rank(fields: ["A_A_B"]) == 1)
        #expect(ClipboardSearch("aab").rank(fields: ["A_B"]) == 0)
        #expect(ClipboardSearch("aab").rank(fields: ["AxaB"]) == 1.0 / 3)
        #expect(ClipboardSearch("abc").rank(fields: ["a👩‍💻bc"]) == 1.0 / 3)
    }

    @Test func databaseMatcherAgreesWithDirectRankingAcrossCacheEvictions() {
        for level in [ClipboardSearch.Level.literal, .initials, .fuzzy] {
            let search = ClipboardSearch("lp", level: level)
            let matcher = ClipboardSearch.Matcher(search)
            let samples = ["Loki Phrase", "lxp", "help", "Loki\nPhrase", "历史", "普通文本"]
            for index in 0..<300 {
                let fields = ["Entry \(index)", "Demo", samples[index % samples.count]]
                #expect(matcher.rank(fields: fields) == search.rank(fields: fields))
            }
        }
    }
}
