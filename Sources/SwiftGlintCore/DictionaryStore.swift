import CoreServices
import Foundation
import SQLite3

public struct DictionaryStatus: Equatable, Sendable {
    public let hasCEDICT: Bool
    public let hasECDICT: Bool
    public let entryCount: Int?

    public var isReady: Bool { hasCEDICT && hasECDICT }
    public var hasOfflineData: Bool { hasCEDICT || hasECDICT }
}

public final class DictionaryStore: @unchecked Sendable {
    public let status: DictionaryStatus

    private let cedict: ReadOnlyDatabase?
    private let ecdict: ReadOnlyDatabase?
    private let reverseIndex: ReadOnlyDatabase?
    private let lock = NSLock()
    private var cache: [CacheKey: [DictionaryEntry]] = [:]
    private var recency: [CacheKey] = []
    private static let resultLimit = 6
    private static let cacheCapacity = 256

    public static func installedDirectories() -> [URL] {
        let support = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SwiftGlint/Dictionaries", isDirectory: true)
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("Dictionaries", isDirectory: true)
        let legacy = URL(fileURLWithPath: "/Applications/Glint.app/Contents/Resources", isDirectory: true)
        return [support, bundled, legacy].compactMap { $0 }
    }

    public init(directories: [URL] = DictionaryStore.installedDirectories()) {
        let cedict = Self.open(
            in: directories, folder: "dict-cedict", file: "cedict.sqlite3",
            probe: """
            SELECT terms.term, terms.entry_id, senses.sense_order, senses.gloss
            FROM terms JOIN senses USING (entry_id) LIMIT 0
            """
        )
        let ecdict = Self.open(
            in: directories, folder: "dict-ecdict", file: "ecdict_rank.sqlite3",
            probe: """
            SELECT ranks.term, ranks.english, frequency, collins, oxford, exam_tag, pos.parts_of_speech
            FROM ranks LEFT JOIN english_parts_of_speech AS pos ON pos.english_key = lower(ranks.english) LIMIT 0
            """
        )
        self.cedict = cedict?.database
        self.ecdict = ecdict?.database
        let index = ecdict.flatMap {
            ReadOnlyDatabase(url: $0.url.deletingLastPathComponent().appendingPathComponent("english_index.sqlite3"),
                             checking: "SELECT english, term FROM english_index LIMIT 0")
        }
        if let revision = ecdict?.database.metadata("source_checksum"),
           index?.metadata("source_checksum") == revision,
           index?.metadata("schema") == ecdict?.database.metadata("schema") {
            reverseIndex = index
        } else {
            reverseIndex = nil
        }
        status = DictionaryStatus(hasCEDICT: cedict != nil, hasECDICT: ecdict != nil,
                                  entryCount: cedict?.database.metadata("entry_count").flatMap(Int.init))
    }

    public func lookup(_ text: String, useSystemFallback: Bool = false) -> [DictionaryEntry] {
        if LookupText.containsChinese(text) { return lookupChinese(text) }
        let results = lookupEnglish(text)
        guard results.isEmpty, useSystemFallback, let word = Self.query(text), word.contains(where: \.isLetter)
        else { return results }
        return cached(.system(word)) {
            let query = word as CFString
            let range = CFRange(location: 0, length: CFStringGetLength(query))
            guard let definition = DCSCopyTextDefinition(nil, query, range)?.takeRetainedValue() as String? else {
                return []
            }
            let text = definition.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return [DictionaryEntry(text: text, spokenEnglish: word, isSystemDefinition: true)]
        }
    }

    public func lookupChinese(_ text: String) -> [DictionaryEntry] {
        guard let term = Self.query(text), LookupText.containsChinese(term) else { return [] }
        return cached(.chinese(term)) {
            let exact = exactChinese(term)
            if !exact.isEmpty || term.count < 2 { return exact }
            let completed = completeChinese(term)
            return completed.isEmpty ? splitChinese(term) : completed
        }
    }

    public func lookupEnglish(_ text: String) -> [DictionaryEntry] {
        guard let word = Self.query(text) else { return [] }
        let key = word.lowercased()
        return cached(.english(key)) {
            let matches = ranksForEnglish(key)
            let pos = partsOfSpeech(for: key)
            let candidates = matches.map { match in
                (match: match, agreement: cedictAgreement(for: match.term, english: key))
            }.sorted { lhs, rhs in
                if lhs.match.rank.englishOrder != rhs.match.rank.englishOrder {
                    return lhs.match.rank.englishOrder < rhs.match.rank.englishOrder
                }
                if lhs.agreement != rhs.agreement { return lhs.agreement > rhs.agreement }
                if lhs.match.term.count != rhs.match.term.count { return lhs.match.term.count < rhs.match.term.count }
                return lhs.match.term < rhs.match.term
            }
            var seen: Set<String> = []
            return candidates.filter { seen.insert($0.match.term).inserted }.prefix(Self.resultLimit).map {
                DictionaryEntry(text: $0.match.term, spokenEnglish: $0.match.english,
                                partsOfSpeech: pos, badges: $0.match.rank.badges)
            }
        }
    }

    private func exactChinese(_ term: String) -> [DictionaryEntry] {
        let glosses = senses(for: term)
        let ranked = ecdict?.rows(
            "SELECT term, english, frequency, collins, oxford, exam_tag FROM ranks WHERE term = ?",
            [term], map: RankedTerm.init
        ) ?? []
        let exactRanks = Dictionary(grouping: ranked, by: { $0.english.lowercased() })
            .mapValues { $0.map(\.rank).min { $0.chineseOrder < $1.chineseOrder } ?? .unranked }

        // Use CC-CEDICT for translations. ECDICT's reverse pairs can be loosely related to the Chinese term.
        let translations = glosses.isEmpty ? ranked.map { Gloss(text: $0.english, isVerb: false) } : glosses
        var seen: Set<String> = []
        let ordered = translations.enumerated().compactMap { offset, gloss -> (Int, Gloss, WordRank)? in
            let key = gloss.englishKey
            guard !key.isEmpty, seen.insert(key).inserted else { return nil }
            let rank = exactRanks[key] ?? indexedRank(for: key) ?? .unranked
            return (offset, gloss, rank)
        }.sorted { lhs, rhs in
            let left = lhs.2.chineseOrder
            let right = rhs.2.chineseOrder
            return left == right ? lhs.0 < rhs.0 : left < right
        }
        return ordered.prefix(Self.resultLimit).map { _, gloss, rank in
            let pos = gloss.isVerb ? [.verb] : partsOfSpeech(for: gloss.englishKey)
            return DictionaryEntry(text: gloss.text, spokenEnglish: gloss.text, partsOfSpeech: pos, badges: rank.badges)
        }
    }

    private func senses(for term: String) -> [Gloss] {
        cedict?.rows(
            """
            SELECT senses.gloss FROM terms JOIN senses USING (entry_id)
            WHERE terms.term = ? ORDER BY terms.entry_id, senses.sense_order
            """,
            [term]
        ) { ReadOnlyDatabase.text($0, 0) }.flatMap(Gloss.parse) ?? []
    }

    private func cedictAgreement(for term: String, english: String) -> Int {
        let keys = senses(for: term).map(\.englishKey)
        if keys.contains(english) { return 2 }
        if keys.contains(where: { $0.hasPrefix(english + " ") || $0.hasSuffix(" " + english) }) { return 1 }
        return 0
    }

    private func partsOfSpeech(for english: String) -> [PartOfSpeech] {
        ecdict?.rows("SELECT parts_of_speech FROM english_parts_of_speech WHERE english_key = ?", [english]) {
            PartOfSpeech.parse(ReadOnlyDatabase.text($0, 0))
        }.first ?? []
    }

    private func indexedRank(for english: String) -> WordRank? {
        guard reverseIndex != nil else { return nil }
        return ranksForEnglish(english).map(\.rank).min { $0.chineseOrder < $1.chineseOrder }
    }

    private func ranksForEnglish(_ english: String) -> [RankedTerm] {
        if let reverseIndex {
            let keys = reverseIndex.rows("SELECT term, english FROM english_index WHERE english = ? COLLATE NOCASE",
                                         [english]) { (ReadOnlyDatabase.text($0, 0), ReadOnlyDatabase.text($0, 1)) }
            return keys.flatMap { term, spelling in
                ecdict?.rows(
                    "SELECT term, english, frequency, collins, oxford, exam_tag FROM ranks WHERE term = ? AND english = ?",
                    [term, spelling], map: RankedTerm.init
                ) ?? []
            }
        }
        // The optional installed index is separate so upstream dictionaries stay byte-for-byte intact.
        return ecdict?.rows(
            "SELECT term, english, frequency, collins, oxford, exam_tag FROM ranks WHERE english = ? COLLATE NOCASE",
            [english], map: RankedTerm.init
        ) ?? []
    }

    private func completeChinese(_ prefix: String) -> [DictionaryEntry] {
        let terms = cedict?.rows(
            "SELECT DISTINCT term FROM terms WHERE term > ? AND term < ? ORDER BY term LIMIT 32",
            [prefix, prefix + "\u{10FFFF}"]
        ) { ReadOnlyDatabase.text($0, 0) } ?? []
        let shortest = terms.sorted { ($0.count, $0) < ($1.count, $1) }.prefix(3)
        return interleave(shortest.map { term in exactChinese(term).map { $0.matching(term) } })
    }

    private func splitChinese(_ term: String) -> [DictionaryEntry] {
        let characters = Array(term)
        var groups: [[DictionaryEntry]] = []
        var offset = 0
        while offset < characters.count, groups.count < Self.resultLimit {
            var length = min(12, characters.count - offset)
            while length > 0 {
                let component = String(characters[offset..<(offset + length)])
                if LookupText.containsChinese(component) {
                    let results = exactChinese(component)
                    if !results.isEmpty {
                        groups.append(results.map { $0.matching(component) })
                        break
                    }
                }
                length -= 1
            }
            offset += max(length, 1)
        }
        return interleave(groups)
    }

    private func interleave(_ groups: [[DictionaryEntry]]) -> [DictionaryEntry] {
        var results: [DictionaryEntry] = []
        var seen: Set<String> = []
        for index in 0..<Self.resultLimit {
            for group in groups where group.indices.contains(index) {
                if seen.insert(group[index].text.lowercased()).inserted { results.append(group[index]) }
                if results.count == Self.resultLimit { return results }
            }
        }
        return results
    }

    private func cached(_ key: CacheKey, load: () -> [DictionaryEntry]) -> [DictionaryEntry] {
        lock.lock()
        defer { lock.unlock() }
        if let results = cache[key] {
            recency.removeAll { $0 == key }
            recency.append(key)
            return results
        }
        let results = load()
        if recency.count == Self.cacheCapacity { cache.removeValue(forKey: recency.removeFirst()) }
        cache[key] = results
        recency.append(key)
        return results
    }

    private static func query(_ input: String) -> String? {
        let text = LookupText.trimmed(input)
        guard !text.isEmpty, text.count <= LookupText.maximumLength, !text.contains("\0") else { return nil }
        return text
    }

    private static func open(in directories: [URL], folder: String, file: String, probe: String)
        -> (url: URL, database: ReadOnlyDatabase)? {
        for directory in directories {
            for base in [directory.appendingPathComponent(folder, isDirectory: true), directory] {
                let url = base.appendingPathComponent(file)
                if let database = ReadOnlyDatabase(url: url, checking: probe) { return (url, database) }
            }
        }
        return nil
    }

    private enum CacheKey: Hashable { case chinese(String), english(String), system(String) }
}

private struct WordRank {
    let frequency: Int
    let collins: Int
    let oxford: Int
    let exam: Int

    static let unranked = WordRank(frequency: 0, collins: 0, oxford: 0, exam: 0)
    // The vendored column is an ordinal corpus rank. Zero means no rank in some dictionary revisions.
    var frequencyOrder: Int { frequency > 0 ? frequency : .max }
    var chineseOrder: (Int, Int, Int, Int) { (-oxford, -collins, -exam, frequencyOrder) }
    var englishOrder: (Int, Int, Int, Int) { (frequencyOrder, -collins, -oxford, -exam) }
    var badges: [String] {
        var labels: [String] = []
        if oxford > 0 { labels.append("Oxford") }
        if exam > 0 { labels.append("考试词汇") }
        return labels
    }
}

private struct RankedTerm {
    let term: String
    let english: String
    let rank: WordRank

    init(_ row: OpaquePointer) {
        term = ReadOnlyDatabase.text(row, 0)
        english = ReadOnlyDatabase.text(row, 1)
        rank = WordRank(frequency: Int(sqlite3_column_int(row, 2)), collins: Int(sqlite3_column_int(row, 3)),
                        oxford: Int(sqlite3_column_int(row, 4)), exam: Int(sqlite3_column_int(row, 5)))
    }
}
