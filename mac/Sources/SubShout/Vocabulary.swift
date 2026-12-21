import Foundation

/// Validation shared by the settings editor and transcription requests.
/// Errors identify positions, never the user's vocabulary text.
enum Vocabulary {
    static let maximumEntries = 128
    static let maximumPhraseBytes = 256

    /// Keep the text-file syntax at the storage boundary, not in editable fields.
    struct Row: Identifiable, Equatable {
        let id = UUID()
        var heard: String
        var replacement: String

        init(_ entry: String = "") {
            let parts = entry.components(separatedBy: " => ")
            heard = parts[0]
            replacement = parts.count == 2 ? parts[1] : ""
        }
    }

    static func entries(from rows: [Row]) throws -> [String] {
        let lines = try rows.enumerated().map { index, row in
            guard !row.heard.contains("=>"), !row.replacement.contains("=>") else {
                throw ValidationError.reservedSeparator(index + 1)
            }
            let heard = row.heard.trimmingCharacters(in: .whitespacesAndNewlines)
            let replacement = row.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !heard.isEmpty else { throw ValidationError.emptyPhrase(index + 1) }
            return replacement.isEmpty ? heard : "\(heard) => \(replacement)"
        }
        return try normalize(lines)
    }

    enum ValidationError: LocalizedError, Equatable {
        case emptyPhrase(Int)
        case reservedSeparator(Int)
        case controlCharacter(Int)
        case invalidRule(Int)
        case conflictingRule(Int)
        case phraseTooLong(Int)
        case tooManyEntries
        case invalidFile

        var errorDescription: String? {
            switch self {
            case .emptyPhrase(let position):
                return "Enter a word or phrase in row \(position)."
            case .reservedSeparator(let position):
                return "Row \(position): use the two fields instead of typing =>."
            case .controlCharacter(let position):
                return "Entry \(position) contains a non-whitespace control character."
            case .invalidRule(let position):
                return "Entry \(position) must have one phrase on each side of =>."
            case .conflictingRule(let position):
                return "Entry \(position) gives a different spelling for an earlier phrase."
            case .phraseTooLong(let position):
                return "Entry \(position) exceeds \(Vocabulary.maximumPhraseBytes) UTF-8 bytes."
            case .invalidFile:
                return "Choose a UTF-8 text file up to 64 KB."
            case .tooManyEntries:
                return "Use at most \(Vocabulary.maximumEntries) unique words or phrases."
            }
        }
    }

    static func importing(_ url: URL, into draft: String) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: 65_537) ?? Data()
        guard data.count <= 65_536, let text = String(data: data, encoding: .utf8) else {
            throw ValidationError.invalidFile
        }
        let imported = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        return try parse(draft + "\n" + imported).joined(separator: "\n")
    }

    /// Blank editor lines are separators, not vocabulary entries.
    static func parse(_ text: String) throws -> [String] {
        let lines = text.components(separatedBy: .newlines)
            .filter { !$0.unicodeScalars.allSatisfy(isWhitespace) }
        return try normalize(lines)
    }

    /// Preserve first spelling/order while collapsing whitespace and duplicates.
    static func normalize(_ entries: [String]) throws -> [String] {
        var normalized: [String] = []
        var terms: Set<String> = []
        var rules: [String: String] = [:]
        for (index, entry) in entries.enumerated() {
            for scalar in entry.unicodeScalars {
                switch scalar.properties.generalCategory {
                case .control, .format, .surrogate, .privateUse, .unassigned:
                    if !isWhitespace(scalar) {
                        throw ValidationError.controlCharacter(index + 1)
                    }
                default:
                    break
                }
            }
            let parts = entry.components(separatedBy: "=>").map { part in
                part.unicodeScalars.split(whereSeparator: isWhitespace)
                    .map { String(String.UnicodeScalarView($0)) }.joined(separator: " ")
            }
            if parts == [""] { throw ValidationError.emptyPhrase(index + 1) }
            guard parts.count <= 2, !parts.contains("") else {
                throw ValidationError.invalidRule(index + 1)
            }
            let phrase = parts.joined(separator: " => ")
            guard phrase.utf8.count <= maximumPhraseBytes else {
                throw ValidationError.phraseTooLong(index + 1)
            }
            let key = folded(parts[0])
            if parts.count == 2 {
                if let previous = rules[key] {
                    guard previous == parts[1] else { throw ValidationError.conflictingRule(index + 1) }
                    continue
                }
                rules[key] = parts[1]
            } else if !terms.insert(key).inserted {
                continue
            }
            normalized.append(phrase)
            guard normalized.count <= maximumEntries else { throw ValidationError.tooManyEntries }
        }
        return normalized
    }

    static func boostTerms(_ entries: [String]) -> [String] {
        var seen: Set<String> = []
        return entries.map { $0.components(separatedBy: " => ")[0] }
            .filter { seen.insert(folded($0)).inserted }
    }

    static func apply(_ entries: [String], to text: String) -> String {
        let rules = entries.map { $0.components(separatedBy: " => ") }
            .filter { $0.count == 2 }
            .sorted { folded($0[0]).utf16.count > folded($1[0]).utf16.count }
        guard !rules.isEmpty else { return text }

        // Literal alternatives, longest first. Possessive whitespace cannot backtrack.
        let alternatives = rules.map { rule in
            let words = rule[0].components(separatedBy: " ").map(NSRegularExpression.escapedPattern(for:))
            return "(" + words.joined(separator: #"[\s\x1c-\x1f]++"#) + ")"
        }.joined(separator: "|")
        let pattern = #"(?<![\p{L}\p{M}\p{N}_])(?:\#(alternatives))(?![\p{L}\p{M}\p{N}_])"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return text
        }
        var result = ""
        var cursor = text.startIndex
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text),
                  let index = rules.indices.first(where: { match.range(at: $0 + 1).location != NSNotFound })
            else { continue }
            result += text[cursor..<range.lowerBound]
            result += rules[index][1]
            cursor = range.upperBound
        }
        result += text[cursor...]
        return result
    }

    private static func folded(_ phrase: String) -> String {
        phrase.folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    // Match Python str.isspace(), including its four information separators.
    private static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || (0x1C...0x1F).contains(scalar.value)
    }
}
