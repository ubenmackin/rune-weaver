// Rune Weaver LLM Tests — OpenAI-compatible image generation client tests.

import Foundation
@testable import RuneWeaverCore
@testable import RuneWeaverLLM
import Testing

@Suite("Image Generation Client")
struct ImageGenerationClientTests {
    @Test
    func `requestBody carries exactly the expected keys and values`() throws {
        let data = try OpenAIImageGenerationClient.requestBody(
            model: "gpt-image-1",
            prompt: "a red fox",
            size: "1024x1024"
        )
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(object?.keys.sorted() == ["model", "n", "prompt", "response_format", "size"])
        #expect(object?["model"] as? String == "gpt-image-1")
        #expect(object?["prompt"] as? String == "a red fox")
        #expect(object?["n"] as? Int == 1)
        #expect(object?["size"] as? String == "1024x1024")
        #expect(object?["response_format"] as? String == "b64_json")
    }

    @Test
    func `requestBody serializes with sorted keys`() throws {
        let data = try OpenAIImageGenerationClient.requestBody(
            model: "m",
            prompt: "p",
            size: "256x256"
        )
        let text = String(decoding: data, as: UTF8.self)
        let modelRange = try #require(text.range(of: "\"model\""))
        let nRange = try #require(text.range(of: "\"n\""))
        let promptRange = try #require(text.range(of: "\"prompt\""))
        let formatRange = try #require(text.range(of: "\"response_format\""))
        let sizeRange = try #require(text.range(of: "\"size\""))
        #expect(modelRange.lowerBound < nRange.lowerBound)
        #expect(nRange.lowerBound < promptRange.lowerBound)
        #expect(promptRange.lowerBound < formatRange.lowerBound)
        #expect(formatRange.lowerBound < sizeRange.lowerBound)
    }

    @Test
    func `parseResponse decodes b64_json into raw bytes`() throws {
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])
        let payload = #"{"data":[{"b64_json":"\#(bytes.base64EncodedString())"}]}"#
        let decoded = try OpenAIImageGenerationClient.parseResponse(Data(payload.utf8))
        #expect(decoded == bytes)
    }

    @Test
    func `parseResponse throws on url-only payload`() {
        let payload = #"{"data":[{"url":"https://example.com/image.png"}]}"#
        #expect(throws: LLMProviderError.self) {
            _ = try OpenAIImageGenerationClient.parseResponse(Data(payload.utf8))
        }
    }

    @Test
    func `parseResponse throws on garbage payload`() {
        #expect(throws: LLMProviderError.self) {
            _ = try OpenAIImageGenerationClient.parseResponse(Data("not json".utf8))
        }
    }

    @Test
    func `parseResponse throws when b64_json is empty`() {
        let payload = #"{"data":[{"b64_json":""}]}"#
        #expect(throws: LLMProviderError.self) {
            _ = try OpenAIImageGenerationClient.parseResponse(Data(payload.utf8))
        }
    }

    @Test
    func `parseResponse throws when b64_json is not valid base64`() {
        let payload = #"{"data":[{"b64_json":"@@@@"}]}"#
        #expect(throws: LLMProviderError.self) {
            _ = try OpenAIImageGenerationClient.parseResponse(Data(payload.utf8))
        }
    }

    @Test
    func `parseResponse throws on payload without data array`() {
        let payload = #"{"created":1}"#
        #expect(throws: LLMProviderError.self) {
            _ = try OpenAIImageGenerationClient.parseResponse(Data(payload.utf8))
        }
    }

    @Test
    func `factory returns nil when no provider opts in`() {
        let llm = LLMConfig(providers: [
            "openrouter": ProviderConfig(enabled: true, model: "gpt-4o-mini")
        ])
        #expect(LLMProviderFactory.makeImageGenerationClient(from: llm) == nil)
    }

    @Test
    func `factory skips disabled opted-in provider`() {
        let llm = LLMConfig(providers: [
            "openrouter": ProviderConfig(
                enabled: false,
                model: "gpt-4o-mini",
                supportsImageGeneration: true
            )
        ])
        #expect(LLMProviderFactory.makeImageGenerationClient(from: llm) == nil)
    }

    @Test
    func `factory picks the first sorted opted-in provider`() {
        let llm = LLMConfig(providers: [
            "zeta": ProviderConfig(
                enabled: true,
                model: "zeta-model",
                supportsImageGeneration: true
            ),
            "alpha": ProviderConfig(
                enabled: true,
                model: "alpha-model",
                supportsImageGeneration: true
            )
        ])
        let client = LLMProviderFactory.makeImageGenerationClient(from: llm) as? OpenAIImageGenerationClient
        #expect(client?.model == "alpha-model")
    }

    @Test
    func `factory prefers imageModel over model`() {
        let llm = LLMConfig(providers: [
            "openrouter": ProviderConfig(
                enabled: true,
                model: "chat-model",
                supportsImageGeneration: true,
                imageModel: "gpt-image-1"
            )
        ])
        let client = LLMProviderFactory.makeImageGenerationClient(from: llm) as? OpenAIImageGenerationClient
        #expect(client?.model == "gpt-image-1")
    }

    @Test
    func `factory skips opted-in provider with no model`() {
        let llm = LLMConfig(providers: [
            "alpha": ProviderConfig(enabled: true, supportsImageGeneration: true),
            "beta": ProviderConfig(
                enabled: true,
                model: "beta-model",
                supportsImageGeneration: true
            )
        ])
        let client = LLMProviderFactory.makeImageGenerationClient(from: llm) as? OpenAIImageGenerationClient
        #expect(client?.model == "beta-model")
    }
}
