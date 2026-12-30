import Foundation

nonisolated struct ClipboardSearch {
    enum Level: Int, Sendable {
        case literal, initials, fuzzy
        var next: Self? { Self(rawValue: rawValue + 1) }
    }

    let query: String
    let level: Level
    private let queryIsSingleLine: Bool
    private let tokens: [Token]
    var isEmpty: Bool { query.isEmpty }

    init(_ query: String, level: Level = .fuzzy) {
        self.level = level
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        queryIsSingleLine = self.query.rangeOfCharacter(from: .newlines) == nil
        var seen: Set<String> = []
        tokens = self.query.split(whereSeparator: \.isWhitespace).compactMap { part in
            let text = String(part)
            return seen.insert(text).inserted ? Token(text) : nil
        }
    }

    // SQLite owns a separate matcher for each query and level. A single-keyword
    // miss proves every line in the row missed, including repeated app metadata.
    // Use exact bytes and bound retained text to 256 KiB per matcher.
    final class Matcher {
        #if PASKET_BENCHMARK
        var evaluations = 0
        #endif
        private let search: ClipboardSearch
        private let singleLiteral: Bool
        private var missedLines = Set<[UInt8]>()
        private static let maxLineBytes = 2_048
        private static let maxLines = 128

        init(_ search: ClipboardSearch) {
            self.search = search
            // Repeated keywords collapse to one token but can still rank as a phrase.
            singleLiteral = search.level == .literal && search.tokens.count == 1 && search.tokens[0].text == search.query
        }

        func rank(fields: [String], imageText: @autoclosure () -> String = "") -> Double {
            rank(fieldCount: fields.count, field: { fields[$0] }, imageText: imageText)
        }

        private func matchesLiteral(_ text: String) -> Bool {
            guard !text.isEmpty else { return false }
            let key = text.utf8.count <= Self.maxLineBytes ? Array(text.utf8) : nil
            if let key, missedLines.contains(key) { return false }
            if search.containsLiteral(search.query, in: text) { return true }
            if let key {
                if missedLines.count == Self.maxLines { missedLines.removeAll(keepingCapacity: true) }
                missedLines.insert(key)
            }
            return false
        }

        // Read SQLite fields lazily. A title hit can finish before decoding the body or OCR.
        func rank(fieldCount: Int, field: (Int) -> String, imageText: () -> String) -> Double {
            if singleLiteral {
                for index in 0..<fieldCount {
                    let value = field(index)
                    // Reuse misses for the title repeated at the start of a multiline body.
                    // containsLiteral also checks Unicode line boundaries in unsplit fields.
                    if value.utf8.contains(UInt8(ascii: "\n")) {
                        if value.components(separatedBy: .newlines).contains(where: matchesLiteral) { return 3 }
                    } else if matchesLiteral(value) { return 3 }
                }
                return search.containsLiteral(search.query, in: imageText()) ? 3 : 0
            }
            var fields: [String] = []
            fields.reserveCapacity(fieldCount)
            for index in 0..<fieldCount {
                let value = field(index)
                if index == 0, search.level == .literal, search.queryIsSingleLine,
                   search.containsLiteral(search.query, in: value) { return 3 }
                fields.append(value)
            }
            guard search.tokens.count == 1 else { return search.rank(fields: fields, imageText: imageText()) }
            var lines = ClipboardSearch.lines(in: fields)
            lines.removeAll { $0.utf8.count <= Self.maxLineBytes && missedLines.contains(Array($0.utf8)) }
            let rank = search.rank(lines: lines, imageText: imageText)
            if rank == 0 {
                for line in lines where line.utf8.count <= Self.maxLineBytes {
                    if missedLines.count == Self.maxLines { missedLines.removeAll(keepingCapacity: true) }
                    missedLines.insert(Array(line.utf8))
                }
            }
            return rank
        }
    }

    private static func lines(in fields: [String]) -> [String] {
        // Every field uses the same boundaries, including bodies containing several file paths.
        fields.flatMap { $0.components(separatedBy: .newlines) }
    }

    func rank(fields: [String], imageText: @autoclosure () -> String = "") -> Double {
        guard !isEmpty else { return 3 }
        return rank(lines: Self.lines(in: fields), imageText: imageText)
    }

    // A positive rank includes the record at this search level. Timeline orders matches by copy time.
    private func rank(lines fields: [String], imageText: () -> String) -> Double {
        if fields.contains(where: { $0.localizedStandardContains(query) }) { return 3 }
        let imageText = imageText()
        if queryIsSingleLine, containsLiteral(query, in: imageText) { return 3 }
        var usesInitials = false
        var usesSubsequence = false
        var totalGap = 0
        var preparedFields: [SearchField]?
        for token in tokens {
            if token.text != query {
                if fields.contains(where: { $0.localizedStandardContains(token.text) }) { continue }
                if containsLiteral(token.text, in: imageText) { continue }
            }
            guard level != .literal else { return 0 }
            // Separate keywords can match different lines. Only prune by a single
            // keyword when no other keyword will need the same prepared fields.
            let prepared = preparedFields ?? fields.compactMap { field -> SearchField? in
                if tokens.count == 1 && !token.couldMatch(field) { return nil }
                return SearchField(field, includeText: level == .fuzzy)
            }
            preparedFields = prepared
            if prepared.contains(where: { token.minimumGap(in: $0.initials, initials: true) != nil }) {
                usesInitials = true
                continue
            }
            guard level == .fuzzy,
                  let gap = prepared.compactMap({ token.minimumGap(in: $0.text) }).min() else { return 0 }
            usesSubsequence = true
            totalGap += gap
        }
        // Keep every accepted ordinary subsequence below initials.
        if usesSubsequence { return 1 / (Double(totalGap) + 2) }
        return usesInitials ? 1 : 2
    }

    func rank(_ item: ClipboardItem) -> Double {
        rank(fields: [item.title, item.content, item.source.name, item.source.bundleIdentifier ?? ""])
    }

    private func containsLiteral(_ value: String, in text: String) -> Bool {
        // Search the whole field first. Only a match spanning a newline needs a per-line check.
        guard !text.isEmpty, let range = text.localizedStandardRange(of: value) else { return false }
        if text[range].unicodeScalars.contains(where: CharacterSet.newlines.contains) {
            return text.components(separatedBy: .newlines).contains { $0.localizedStandardContains(value) }
        }
        return true
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .precomposedStringWithCanonicalMapping
    }

    // Capital I can fold to a dotless i. Let Foundation handle it along with
    // non-ASCII input, including folds that expand into multiple characters.
    private static func foldASCII(_ byte: UInt8) -> UInt8? {
        guard byte < 128, byte != UInt8(ascii: "I") else { return nil }
        return (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte) ? byte + 32 : byte
    }

    private struct SearchField {
        let text: [(character: Character, offset: Int)]
        let initials: [(character: Character, offset: Int)]

        init(_ text: String, includeText: Bool) {
            self.text = includeText ? ClipboardSearch.fold(text).enumerated().map { ($0.element, $0.offset) } : []
            let characters = Array(text)
            var initials: [(character: Character, offset: Int)] = []
            for index in characters.indices {
                let character = characters[index]
                guard character.isLetter || character.isNumber else { continue }
                let previous = index > 0 ? characters[index - 1] : nil
                let next = index + 1 < characters.count ? characters[index + 1] : nil
                let afterSeparator = previous.map { !$0.isLetter && !$0.isNumber } ?? true
                // Recognize separators, camelCase, and acronym boundaries such as XMLParser.
                let caseBoundary = character.isUppercase && (previous?.isLowercase == true
                    || previous?.isNumber == true
                    || (previous?.isUppercase == true && next?.isLowercase == true))
                if afterSeparator || caseBoundary {
                    if let byte = character.asciiValue, let lower = ClipboardSearch.foldASCII(byte) {
                        initials.append((Character(UnicodeScalar(lower)), index))
                    } else {
                        initials.append(contentsOf: ClipboardSearch.fold(String(character)).map { ($0, index) })
                    }
                }
            }
            self.initials = initials
        }
    }

    private struct Token {
        let text: String
        let foldedBytes: [UInt8]
        let length: Int
        let positions: [Character: [Int]]

        init(_ text: String) {
            self.text = text
            let folded = ClipboardSearch.fold(text)
            foldedBytes = Array(folded.utf8)
            let characters = Array(folded)
            length = characters.count
            var positions: [Character: [Int]] = [:]
            for index in characters.indices.reversed() {
                positions[characters[index], default: []].append(index)
            }
            self.positions = positions
        }

        // Both kinds of match need the token in order. Fall back to full folding
        // on Unicode input and on capital I, whose fold depends on the locale.
        func couldMatch(_ field: String) -> Bool {
            guard !foldedBytes.isEmpty else { return false }
            var next = 0
            for byte in field.utf8 {
                guard let lower = ClipboardSearch.foldASCII(byte) else { return true }
                if lower == foldedBytes[next] {
                    next += 1
                    if next == foldedBytes.count { return true }
                }
            }
            return false
        }

        func minimumGap(in text: [(character: Character, offset: Int)], initials: Bool = false) -> Int? {
            guard length > 0 else { return nil }
            // Fuzzy matches must be at least half query characters, with at most three
            // skipped characters per step. Initials allow ordinary word lengths, but
            // still measure the original text rather than an artificially compact acronym.
            let maximumGap = initials ? length * 12 : length
            let maximumStep = initials ? 24 : 3
            struct Window { let start: Int; let end: Int }
            var windows = [[Window]](repeating: [], count: length)
            var bestGap: Int?
            for (character, offset) in text {
                // Descending positions prevent one character from matching twice.
                // The latest start of each reachable prefix gives the tightest window at this end.
                for index in positions[character] ?? [] {
                    windows[index].removeAll { offset - $0.end - 1 > maximumStep }
                    let start: Int
                    if index == 0 { start = offset }
                    else {
                        guard let latest = windows[index - 1].filter({
                            offset - $0.end - 1 <= maximumStep && offset - $0.start - index <= maximumGap
                        }).max(by: { $0.start < $1.start }) else { continue }
                        start = latest.start
                    }
                    windows[index].append(Window(start: start, end: offset))
                    guard index == length - 1 else { continue }
                    // Count skipped grapheme clusters after folding, not bytes or code units.
                    let gap = offset - start + 1 - length
                    guard gap <= maximumGap else { continue }
                    if gap == 0 { return 0 }
                    bestGap = min(bestGap ?? gap, gap)
                }
            }
            return bestGap
        }
    }
}
