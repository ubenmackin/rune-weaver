// Rune Weaver Voice — Stateful streaming sentence chunker for low-latency TTS.

import Foundation

/// Splits streamed LLM text deltas into speakable sentence chunks while suppressing code fences.
public struct SentenceChunker: Sendable {
    /// Minimum chunk length before splitting on regular punctuation.
    public let minChunkChars: Int
    /// Soft maximum length before splitting on a clause boundary or space.
    public let maxChunkChars: Int

    private var buffer = ""
    private var inCodeFence = false
    private var fenceLangBuffer = ""
    private var collectingFenceLang = false
    private var backtickRun = 0
    private var emittedFenceCue = false

    private static let abbreviations: Set<String> = [
        "mr.", "mrs.", "ms.", "dr.", "prof.", "sr.", "jr.",
        "e.g.", "i.e.", "etc.", "vs.", "st.", "ave.", "no.", "fig.",
        "a.m.", "p.m."
    ]

    public init(minChunkChars: Int = 35, maxChunkChars: Int = 260) {
        self.minChunkChars = max(1, minChunkChars)
        self.maxChunkChars = max(self.minChunkChars, maxChunkChars)
    }

    /// Appends a streamed text delta and returns any complete speakable chunks.
    public mutating func append(_ delta: String) -> [String] {
        var emitted: [String] = []
        for character in delta {
            consume(character, into: &emitted)
        }
        drainReadyChunks(into: &emitted)
        return emitted
    }

    /// Flushes any trailing buffered speech at end-of-turn.
    public mutating func finish() -> [String] {
        var emitted: [String] = []
        if inCodeFence, !emittedFenceCue {
            emitted.append(SpeechTextSanitizer.codeCue(for: fenceLangBuffer))
        }
        let remainder = SpeechTextSanitizer.sanitize(buffer)
        buffer = ""
        inCodeFence = false
        collectingFenceLang = false
        fenceLangBuffer = ""
        backtickRun = 0
        if !remainder.isEmpty {
            emitted.append(remainder)
        }
        return emitted
    }

    private mutating func consume(_ character: Character, into emitted: inout [String]) {
        if character == "`" {
            backtickRun += 1
            if backtickRun == 3 {
                backtickRun = 0
                toggleCodeFence(into: &emitted)
            }
            return
        }
        if backtickRun > 0 {
            if !inCodeFence {
                buffer.append(String(repeating: "`", count: backtickRun))
            }
            backtickRun = 0
        }
        if inCodeFence {
            if collectingFenceLang {
                if character == "\n" {
                    collectingFenceLang = false
                } else {
                    fenceLangBuffer.append(character)
                }
            }
            return
        }
        buffer.append(character)
    }

    private mutating func toggleCodeFence(into emitted: inout [String]) {
        if !inCodeFence {
            let before = SpeechTextSanitizer.sanitize(buffer)
            buffer = ""
            if !before.isEmpty {
                emitted.append(before)
            }
            inCodeFence = true
            collectingFenceLang = true
            fenceLangBuffer = ""
            emittedFenceCue = false
        } else {
            inCodeFence = false
            collectingFenceLang = false
            if !emittedFenceCue {
                emitted.append(SpeechTextSanitizer.codeCue(for: fenceLangBuffer))
                emittedFenceCue = true
            }
            fenceLangBuffer = ""
        }
    }

    private mutating func drainReadyChunks(into emitted: inout [String]) {
        while true {
            if let splitIndex = findSentenceSplitIndex(in: buffer) {
                let raw = String(buffer[..<splitIndex])
                buffer = String(buffer[splitIndex...])
                let cleaned = SpeechTextSanitizer.sanitize(raw)
                if !cleaned.isEmpty {
                    emitted.append(cleaned)
                }
                continue
            }
            if buffer.count >= maxChunkChars, let fallbackIndex = findSoftSplitIndex(in: buffer) {
                let raw = String(buffer[..<fallbackIndex])
                buffer = String(buffer[fallbackIndex...])
                let cleaned = SpeechTextSanitizer.sanitize(raw)
                if !cleaned.isEmpty {
                    emitted.append(cleaned)
                }
                continue
            }
            break
        }
    }

    private func findSentenceSplitIndex(in text: String) -> String.Index? {
        if let paragraphRange = text.range(of: "\n\n") {
            let prefix = text[..<paragraphRange.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty {
                return paragraphRange.upperBound
            }
        }
        var idx = text.startIndex
        var count = 0
        while idx < text.endIndex {
            let character = text[idx]
            count += 1
            let nextIdx = text.index(after: idx)
            if count >= minChunkChars, isSentenceTerminator(character), nextIdx < text.endIndex {
                let nextChar = text[nextIdx]
                if nextChar.isWhitespace {
                    if character == ".", shouldSuppressPeriodSplit(in: text, at: idx) {
                        idx = nextIdx
                        continue
                    }
                    return text.index(after: nextIdx)
                }
            }
            idx = nextIdx
        }
        return nil
    }

    private func findSoftSplitIndex(in text: String) -> String.Index? {
        let limit = text.index(text.startIndex, offsetBy: min(maxChunkChars, text.count))
        let window = text[..<limit]
        for separator in ["; ", ", ", " "] {
            if let range = window.range(of: separator, options: .backwards) {
                let dist = text.distance(from: text.startIndex, to: range.upperBound)
                if dist >= minChunkChars {
                    return range.upperBound
                }
            }
        }
        return nil
    }

    private func isSentenceTerminator(_ character: Character) -> Bool {
        character == "." || character == "!" || character == "?"
    }

    private func shouldSuppressPeriodSplit(in text: String, at periodIdx: String.Index) -> Bool {
        // Ignore ellipses (`...`).
        if periodIdx > text.startIndex {
            let prev = text[text.index(before: periodIdx)]
            if prev == "." { return true }
            if prev.isNumber {
                let after = text.index(after: periodIdx)
                if after < text.endIndex, text[after].isNumber {
                    return true
                }
            }
        }
        let after = text.index(after: periodIdx)
        if after < text.endIndex, text[after] == "." { return true }

        // Check trailing word token against common abbreviations.
        let prefix = text[...periodIdx]
        let word = prefix.split(whereSeparator: { $0.isWhitespace }).last.map { String($0).lowercased() } ?? ""
        return Self.abbreviations.contains(word)
    }
}
