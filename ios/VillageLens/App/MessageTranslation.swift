import Foundation

enum MessageTranslation {
    private static let paragraphBreak = try! NSRegularExpression(pattern: #"\r\n|[\r\n]"#)
    private static let kannadaOrParagraphBreak = try! NSRegularExpression(
        pattern: #"\r\n|[\r\n]|[\u0C80-\u0CFF][\u0C80-\u0CFF\u200C\u200D\s\p{P}]*"#)

    struct Part: Equatable {
        let text: String
        let needsTranslation: Bool
    }

    static func joinMessages(_ messages: [String]) -> String {
        messages.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")
    }

    /// Keep Kannada output chunks shorter for reader servers with a fixed response budget.
    static func parts(_ text: String, target: ReaderLanguage) -> [Part] {
        let pattern = target == .kannada ? kannadaOrParagraphBreak : paragraphBreak
        let limit = target == .kannada ? 180 : 500
        let original = text as NSString
        let matches = pattern.matches(in: text, range: NSRange(location: 0, length: original.length))
        var parts: [Part] = []
        var cursor = 0
        for match in matches {
            let range = match.range
            parts.append(contentsOf: chunks(original.substring(with: NSRange(cursor..<range.location)), limit: limit))
            parts.append(Part(text: original.substring(with: range), needsTranslation: false))
            cursor = NSMaxRange(range)
        }
        parts.append(contentsOf: chunks(original.substring(from: cursor), limit: limit))
        return parts
    }

    private static func chunks(_ text: String, limit: Int) -> [Part] {
        var parts: [Part] = []
        var start = text.startIndex
        while start < text.endIndex {
            let scalars = text.unicodeScalars
            var end = scalars.index(start, offsetBy: limit, limitedBy: scalars.endIndex) ?? scalars.endIndex
            if end < scalars.endIndex,
                let space = scalars[start..<end].lastIndex(where: { $0.properties.isWhitespace }),
                space > start
            {
                end = space
            }
            let segment = String(scalars[start..<end])
            parts.append(
                Part(
                    text: segment,
                    needsTranslation: segment.unicodeScalars.contains {
                        $0.properties.isAlphabetic
                    }))
            start = end
        }
        return parts
    }

    static func translate(
        _ text: String, target: ReaderLanguage, using translatePart: (String) async throws -> String
    ) async throws -> String {
        var result = ""
        for part in parts(text, target: target) {
            result += try await translate(part, splitsRemaining: 2, using: translatePart)
        }
        return result
    }

    private static func translate(
        _ part: Part, splitsRemaining: Int, using translatePart: (String) async throws -> String
    ) async throws -> String {
        try Task.checkCancellation()
        guard part.needsTranslation else { return part.text }
        let input = part.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let count = input.unicodeScalars.count
        var output: String
        do {
            output = try await translatePart(input).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch VillageError.translationIncomplete where splitsRemaining > 0 && count > 48 {
            output = ""
            for smaller in chunks(input, limit: (count + 1) / 2) {
                output += try await translate(smaller, splitsRemaining: splitsRemaining - 1, using: translatePart)
            }
        }
        guard !output.isEmpty else { throw VillageError.invalidResponse }
        return part.text.prefix(while: \.isWhitespace) + output
            + String(part.text.reversed().prefix(while: \.isWhitespace).reversed())
    }
}
