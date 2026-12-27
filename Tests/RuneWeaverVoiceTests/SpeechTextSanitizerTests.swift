// Rune Weaver Voice Tests — Markdown-to-speech text sanitizer tests.

@testable import RuneWeaverVoice
import Testing

@Suite("Speech Text Sanitizer")
struct SpeechTextSanitizerTests {
    @Test
    func `Strips headings emphasis links and inline code`() {
        let md = """
        # Summary
        Check **this [guide](https://example.com/docs)** and run `swift build`.
        """
        let spoken = SpeechTextSanitizer.sanitize(md)
        #expect(spoken == "Summary Check this guide and run swift build.")
    }

    @Test
    func `Replaces fenced code block with brief cue`() {
        let md = """
        Try this:
        ```python
        print("hi")
        ```
        Done.
        """
        let spoken = SpeechTextSanitizer.sanitize(md)
        #expect(spoken.contains("I've shared a python code snippet in chat."))
        #expect(!spoken.contains("print"))
        #expect(spoken.hasSuffix("Done."))
    }

    @Test
    func `Simplifies bare URLs to hostname`() {
        let spoken = SpeechTextSanitizer.sanitize("Visit https://www.example.org/very/long?query=1 for details.")
        #expect(spoken == "Visit example.org for details.")
    }

    @Test
    func `Returns empty string for horizontal rules and whitespace`() {
        let spoken = SpeechTextSanitizer.sanitize("\n---\n   \n***\n")
        #expect(spoken.isEmpty)
    }
}
