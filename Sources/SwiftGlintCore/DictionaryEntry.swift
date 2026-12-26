import Foundation

public enum PartOfSpeech: String, Hashable, Sendable {
    case noun, verb, adjective, adverb, pronoun, preposition, conjunction, interjection
    case numeral, determiner, article, auxiliary, particle

    public var abbreviation: String {
        switch self {
        case .noun: "n."
        case .verb: "v."
        case .adjective: "adj."
        case .adverb: "adv."
        case .pronoun: "pron."
        case .preposition: "prep."
        case .conjunction: "conj."
        case .interjection: "int."
        case .numeral: "num."
        case .determiner: "det."
        case .article: "art."
        case .auxiliary: "aux."
        case .particle: "part."
        }
    }

    public static func parse(_ value: String) -> [PartOfSpeech] {
        var seen: Set<PartOfSpeech> = []
        return value.lowercased().split(whereSeparator: { "/,;|".contains($0) }).compactMap { field in
            let token = field.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let part = Self(rawValue: token) ?? allCases.first(where: { $0.abbreviation == token }),
                  seen.insert(part).inserted else { return nil }
            return part
        }
    }
}

extension PartOfSpeech: CaseIterable {}

public struct DictionaryEntry: Hashable, Sendable {
    public let text: String
    public let spokenEnglish: String
    public let partsOfSpeech: [PartOfSpeech]
    public let badges: [String]
    /// The original Chinese term when a completion or a component supplied this result.
    public let matchedTerm: String?
    public let isSystemDefinition: Bool

    public init(text: String, spokenEnglish: String, partsOfSpeech: [PartOfSpeech] = [],
                badges: [String] = [], matchedTerm: String? = nil, isSystemDefinition: Bool = false) {
        self.text = text
        self.spokenEnglish = spokenEnglish
        self.partsOfSpeech = partsOfSpeech
        self.badges = badges
        self.matchedTerm = matchedTerm
        self.isSystemDefinition = isSystemDefinition
    }

    public var partOfSpeechLabel: String {
        partsOfSpeech.map(\.abbreviation).joined(separator: " / ")
    }

    func matching(_ term: String) -> Self {
        Self(text: text, spokenEnglish: spokenEnglish, partsOfSpeech: partsOfSpeech, badges: badges, matchedTerm: term)
    }
}

struct Gloss {
    let text: String
    let isVerb: Bool

    var englishKey: String {
        let headword = text.components(separatedBy: " (").first ?? text
        return headword.trimmingCharacters(in: .whitespaces).lowercased()
    }

    static func parse(_ raw: String) -> [Gloss] {
        var depth = 0
        var start = raw.startIndex
        var fields: [Substring] = []
        for index in raw.indices {
            switch raw[index] {
            case "(": depth += 1
            case ")": depth = max(0, depth - 1)
            case ";" where depth == 0:
                fields.append(raw[start..<index])
                start = raw.index(after: index)
            default: break
            }
        }
        fields.append(raw[start...])
        return fields.compactMap { field in
            var text = field.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = text.lowercased()
            let notes = ["cl:", "variant of ", "old variant of ", "also written ", "also pr. ", "see also "]
            guard !notes.contains(where: lower.hasPrefix) else { return nil }
            // Strip usage labels and omit standalone grammar notes. Keep meaning-bearing qualifiers after the gloss.
            while text.hasPrefix("("), let end = text.firstIndex(of: ")") {
                text = text[text.index(after: end)...].trimmingCharacters(in: .whitespaces)
            }
            let isVerb = text.hasPrefix("to ")
            if isVerb { text = String(text.dropFirst(3)) }
            guard text.first?.isASCII == true, text.contains(where: \.isLetter) else { return nil }
            return Gloss(text: text, isVerb: isVerb)
        }
    }
}

public enum LookupText {
    public static let maximumLength = 64

    public static func containsChinese(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x323AF: true
            default: false
            }
        }
    }

    public static func trimmed(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
