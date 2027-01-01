// Rune Weaver iOS — GFM table normalization and URL safety allowlist mirroring Web MarkdownText.

import Foundation

enum MarkdownSanitizer {
    /// Normalizes informal table delimiters and separates adjacent horizontal rules from tables.
    static func normalize(_ text: String) -> String {
        let separated = text.replacingOccurrences(
            of: #"(\|[\r\n]+)(---+|\*\*\*+|___+)"#,
            with: "$1\n$2",
            options: .regularExpression
        )
        var lines = separated.components(separatedBy: .newlines)
        guard lines.count > 1 else { return separated }
        for index in 0 ..< (lines.count - 1) {
            let current = lines[index]
            let next = lines[index + 1]
            let trimmedNext = next.trimmingCharacters(in: .whitespaces)
            guard current.contains("|"),
                  isTableDelimiterCandidate(trimmedNext)
            else { continue }

            let headerCols = splitPipeCells(current).count
            let nextCells = splitPipeCells(trimmedNext)
            if nextCells.count < headerCols || trimmedNext.contains("+") {
                let delim = Array(repeating: "---", count: max(1, headerCols)).joined(separator: " | ")
                lines[index + 1] = "| \(delim) |"
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Allowlists safe outbound link schemes only (`https`, `http`, `mailto`).
    static func isSafeExternalURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "https" || scheme == "http" || scheme == "mailto"
    }

    private static func isTableDelimiterCandidate(_ text: String) -> Bool {
        guard text.range(of: #"[-+]{2,}"#, options: .regularExpression) != nil else { return false }
        return text.range(of: #"^[\s|:\-+]+$"#, options: .regularExpression) != nil
    }

    private static func splitPipeCells(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.split(separator: "|", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
    }
}
