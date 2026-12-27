// Rune Weaver Voice Tests — Streaming sentence chunker unit tests.

@testable import RuneWeaverVoice
import Testing

@Suite("Sentence Chunker")
struct SentenceChunkerTests {
    @Test
    func `Splits completed sentences across streamed deltas`() {
        var chunker = SentenceChunker(minChunkChars: 10, maxChunkChars: 120)
        var out: [String] = []
        out += chunker.append("Hello there, welcome ")
        out += chunker.append("to Rune Weaver. ")
        out += chunker.append("How can I help you today?")
        out += chunker.finish()

        #expect(out.count == 2)
        #expect(out[0] == "Hello there, welcome to Rune Weaver.")
        #expect(out[1] == "How can I help you today?")
    }

    @Test
    func `Guards common abbreviations and decimals`() {
        var chunker = SentenceChunker(minChunkChars: 5, maxChunkChars: 200)
        let first = chunker.append("Meet Dr. Smith at 3.14 p.m. near e.g. Main St. tomorrow. ")
        let rest = chunker.finish()
        let combined = first + rest

        #expect(combined.count == 1)
        #expect(combined[0].contains("Dr. Smith"))
        #expect(combined[0].contains("3.14"))
    }

    @Test
    func `Suppresses fenced code blocks and emits a spoken cue`() {
        var chunker = SentenceChunker(minChunkChars: 5, maxChunkChars: 200)
        var out: [String] = []
        out += chunker.append("Here is an example:\n```swift\n")
        out += chunker.append("let secret = 42\nprint(secret)\n")
        out += chunker.append("```\nHope that helps!")
        out += chunker.finish()

        #expect(out.contains("Here is an example:"))
        #expect(out.contains("I've shared a swift code snippet in chat."))
        #expect(out.contains("Hope that helps!"))
        #expect(out.allSatisfy { !$0.contains("let secret") })
    }

    @Test
    func `Breaks overly long clauses at soft boundaries`() {
        var chunker = SentenceChunker(minChunkChars: 20, maxChunkChars: 50)
        let longText = "This is a deliberately long clause without ending punctuation, so the chunker breaks cleanly on a comma boundary"
        let out = chunker.append(longText) + chunker.finish()
        #expect(out.count >= 2)
    }
}
