// Rune Weaver Voice — Converts assistant Markdown into natural spoken text.

import Foundation

/// Strips Markdown syntax, code fences, and verbose URLs so TTS reads cleanly.
public enum SpeechTextSanitizer {
    /// Default spoken cue replacing a fenced code block.
    public static let genericCodeCue = "I've shared a code snippet in chat."

    /// Builds a brief spoken cue for a fenced code block with an optional language tag.
    public static func codeCue(for language: String) -> String {
        let cleaned = language.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .filter { $0.isLetter || $0.isNumber || $0 == "+" || $0 == "#" }
        guard !cleaned.isEmpty, cleaned.count <= 16 else {
            return genericCodeCue
        }
        return "I've shared a \(cleaned) code snippet in chat."
    }

    /// Sanitizes full Markdown text into plain spoken prose.
    public static func sanitize(_ markdown: String) -> String {
        let withoutFences = replaceCodeFences(in: markdown)
        let lines = withoutFences.components(separatedBy: .newlines)
        var cleanedLines: [String] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || isHorizontalRule(trimmed) || isTableDivider(trimmed) {
                continue
            }
            var processed = stripBlockPrefixes(trimmed)
            processed = processed.replacingOccurrences(of: "|", with: ", ")
            cleanedLines.append(processed)
        }
        var text = cleanedLines.joined(separator: " ")
        text = stripInlineMarkdown(text)
        text = simplifyURLs(text)
        text = stripHTMLTags(text)
        text = collapseWhitespace(text)
        return text
    }

    private static func replaceCodeFences(in input: String) -> String {
        let lines = input.components(separatedBy: .newlines)
        var output: [String] = []
        var inFence = false
        var previousWasCue = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if !inFence {
                    inFence = true
                    let lang = String(trimmed.dropFirst(3))
                    if !previousWasCue {
                        output.append(codeCue(for: lang))
                        previousWasCue = true
                    }
                } else {
                    inFence = false
                }
                continue
            }
            if !inFence {
                output.append(line)
                if !trimmed.isEmpty {
                    previousWasCue = false
                }
            }
        }
        return output.joined(separator: "\n")
    }

    private static func isHorizontalRule(_ line: String) -> Bool {
        let stripped = line.filter { !$0.isWhitespace }
        guard stripped.count >= 3 else { return false }
        return stripped.allSatisfy { $0 == "-" }
            || stripped.allSatisfy { $0 == "*" }
            || stripped.allSatisfy { $0 == "_" }
    }

    private static func isTableDivider(_ line: String) -> Bool {
        guard line.contains("|") else { return false }
        let chars = line.filter { !$0.isWhitespace }
        return !chars.isEmpty && chars.allSatisfy { $0 == "|" || $0 == "-" || $0 == ":" }
    }

    private static func stripBlockPrefixes(_ line: String) -> String {
        var result = line
        while result.hasPrefix("#") || result.hasPrefix(">") {
            result.removeFirst()
            result = result.trimmingCharacters(in: .whitespaces)
        }
        if result.hasPrefix("- ") || result.hasPrefix("* ") || result.hasPrefix("+ ") {
            result = String(result.dropFirst(2))
        }
        return result
    }

    private static func stripInlineMarkdown(_ text: String) -> String {
        var result = text
        // Markdown links `[label](url)` collapse to spoken `label`.
        result = replaceRegex(#"!\[([^\]]*)\]\([^)]+\)"#, in: result, with: "$1")
        result = replaceRegex(#"\[([^\]]+)\]\([^)]+\)"#, in: result, with: "$1")
        // Inline code backticks and emphasis markers.
        result = result.replacingOccurrences(of: "`", with: "")
        result = replaceRegex(#"\*\*([^*]+)\*\*"#, in: result, with: "$1")
        result = replaceRegex(#"__([^_]+)__"#, in: result, with: "$1")
        result = replaceRegex(#"~~([^~]+)~~"#, in: result, with: "$1")
        result = replaceRegex(#"(?<!\w)\*([^*]+)\*(?!\w)"#, in: result, with: "$1")
        result = replaceRegex(#"(?<!\w)_([^_]+)_(?!\w)"#, in: result, with: "$1")
        return result
    }

    private static func simplifyURLs(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"https?://[^\s)]+"#) else {
            return text
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        var mutable = text
        for match in matches.reversed() {
            guard let range = Range(match.range, in: mutable) else { continue }
            let raw = String(mutable[range])
            let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: ".,;!?"))
            let suffix = String(raw.dropFirst(trimmed.count))
            let host = URL(string: trimmed)?.host?.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
            mutable.replaceSubrange(range, with: (host ?? "a link") + suffix)
        }
        return mutable
    }

    private static func stripHTMLTags(_ text: String) -> String {
        replaceRegex(#"<[^>]{1,120}>"#, in: text, with: " ")
    }

    private static func collapseWhitespace(_ text: String) -> String {
        replaceRegex(#"\s+"#, in: text, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replaceRegex(_ pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }
}
