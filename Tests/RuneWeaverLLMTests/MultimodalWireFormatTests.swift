// Rune Weaver LLM Tests — Multimodal wire formatting and provider supportsVision tests.

import Foundation
@testable import RuneWeaverCore
@testable import RuneWeaverLLM
import Testing

@Suite("Multimodal Wire Format and Provider Vision")
struct MultimodalWireFormatTests {
    @Test
    func `LLMProviderFactory propagates supportsVision to LlamaCppProvider and OpenAICompatibleProvider`() {
        // LlamaCpp: default false, explicit true
        let llamaDefault = LLMProviderFactory.makeProvider(
            entryName: "local",
            config: ProviderConfig(enabled: true, providerType: "llamacpp")
        )
        #expect(llamaDefault?.modelInfo.supportsVision == false)

        let llamaVision = LLMProviderFactory.makeProvider(
            entryName: "local",
            config: ProviderConfig(enabled: true, providerType: "llamacpp", supportsVision: true)
        )
        #expect(llamaVision?.modelInfo.supportsVision == true)

        // MLX: default false, explicit true propagates instead of dropping
        let mlxDefault = LLMProviderFactory.makeProvider(
            entryName: "mlx",
            config: ProviderConfig(enabled: true, providerType: "mlx")
        )
        #expect(mlxDefault?.modelInfo.supportsVision == false)

        let mlxVision = LLMProviderFactory.makeProvider(
            entryName: "mlx",
            config: ProviderConfig(enabled: true, providerType: "mlx", supportsVision: true)
        )
        #expect(mlxVision?.modelInfo.supportsVision == true)

        // OpenAI-compatible: default true, explicit false
        let openAIDefault = LLMProviderFactory.makeProvider(
            entryName: "openrouter",
            config: ProviderConfig(enabled: true, providerType: "openai")
        )
        #expect(openAIDefault?.modelInfo.supportsVision == true)

        let openAITextOnly = LLMProviderFactory.makeProvider(
            entryName: "openrouter",
            config: ProviderConfig(enabled: true, providerType: "openai", supportsVision: false)
        )
        #expect(openAITextOnly?.modelInfo.supportsVision == false)
    }

    @Test
    func `openAIChatRequestBody injects user image_url following tool screenshot result`() throws {
        let callID = "call_screenshot_1"
        let screenshotJSON = """
        {
          "displayIndex" : 0,
          "scaledHeight" : 832,
          "scaledWidth" : 1280,
          "screenshotDataURL" : "data:image\\/jpeg;base64,\\/9j\\/4AAQSkZJRg==",
          "screenshotHash" : "hash_xyz"
        }
        """

        let messages = [
            Message(role: .user, content: "Take a screenshot"),
            Message(role: .assistant, content: ToolInput.placeholderContent(for: [
                ToolInput(toolName: "desktop.screenshot", argumentsJSON: "{}", callID: callID)
            ])),
            Message(role: .tool, content: screenshotJSON, toolCallID: callID)
        ]

        let bodyData = try openAIChatRequestBody(
            model: "qwen-3.6",
            messages: messages,
            tools: [],
            stream: true
        )

        let json = try JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
        let wireMessages = try #require(json?["messages"] as? [[String: Any]])

        // Expect: 0: user "Take a screenshot" 1: assistant with tool_calls 2: tool with cleaned
        // metadata string (no huge base64) 3: injected user message with image_url
        try #require(wireMessages.count == 4)

        let toolMsg = wireMessages[2]
        #expect((toolMsg["role"] as? String) == "tool")
        #expect((toolMsg["tool_call_id"] as? String) == callID)
        let toolContent = try #require(toolMsg["content"] as? String)
        #expect(toolContent.contains("\"screenshotDataURL\": \"[image attached]\""))
        #expect(!toolContent.contains("/9j/4AAQSkZJRg=="))

        let injectedUserMsg = wireMessages[3]
        #expect((injectedUserMsg["role"] as? String) == "user")
        let contentParts = try #require(injectedUserMsg["content"] as? [[String: Any]])
        try #require(contentParts.count == 2)
        #expect((contentParts[0]["type"] as? String) == "text")
        #expect((contentParts[1]["type"] as? String) == "image_url")
        let imgObj = try #require(contentParts[1]["image_url"] as? [String: Any])
        #expect((imgObj["url"] as? String) == "data:image/jpeg;base64,/9j/4AAQSkZJRg==")
    }

    @Test
    func `openAIChatRequestBody splits user message with inline data URL into text and image_url`() throws {
        let messages = [
            Message(role: .user, content: "Describe this image:\ndata:image/jpeg;base64,/9j/4AAQSkZJRg==")
        ]

        let bodyData = try openAIChatRequestBody(
            model: "qwen-3.6",
            messages: messages,
            tools: [],
            stream: true
        )

        let json = try JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
        let wireMessages = try #require(json?["messages"] as? [[String: Any]])
        try #require(wireMessages.count == 1)

        let userMsg = wireMessages[0]
        #expect((userMsg["role"] as? String) == "user")
        let contentParts = try #require(userMsg["content"] as? [[String: Any]])
        try #require(contentParts.count == 2)
        #expect((contentParts[0]["type"] as? String) == "text")
        #expect((contentParts[0]["text"] as? String) == "Describe this image:")
        #expect((contentParts[1]["type"] as? String) == "image_url")
        let imgObj = try #require(contentParts[1]["image_url"] as? [String: Any])
        #expect((imgObj["url"] as? String) == "data:image/jpeg;base64,/9j/4AAQSkZJRg==")
    }

    @Test
    func `openAIChatRequestBody preserves plain string content when no images present`() throws {
        let messages = [
            Message(role: .user, content: "Hello world"),
            Message(role: .tool, content: #"{"result":"ok"}"#, toolCallID: "call_1")
        ]

        let bodyData = try openAIChatRequestBody(
            model: "gpt-4o",
            messages: messages,
            tools: [],
            stream: false
        )

        let json = try JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
        let wireMessages = try #require(json?["messages"] as? [[String: Any]])
        try #require(wireMessages.count == 2)

        #expect(wireMessages[0]["content"] as? String == "Hello world")
        #expect(wireMessages[1]["content"] as? String == #"{"result":"ok"}"#)
    }

    @Test
    func `openAIResponsesRequestBody injects user input_image following tool screenshot result`() throws {
        let callID = "call_screenshot_1"
        let screenshotJSON = """
        {
          "displayIndex" : 0,
          "scaledHeight" : 832,
          "scaledWidth" : 1280,
          "screenshotDataURL" : "data:image\\/jpeg;base64,\\/9j\\/4AAQSkZJRg==",
          "screenshotHash" : "hash_xyz"
        }
        """

        let messages = [
            Message(role: .user, content: "Take a screenshot"),
            Message(role: .assistant, content: ToolInput.placeholderContent(for: [
                ToolInput(toolName: "desktop.screenshot", argumentsJSON: "{}", callID: callID)
            ])),
            Message(role: .tool, content: screenshotJSON, toolCallID: callID)
        ]

        let bodyData = try openAIResponsesRequestBody(
            model: "qwen-3.6",
            messages: messages,
            tools: [],
            stream: true
        )

        let json = try JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
        let wireInput = try #require(json?["input"] as? [[String: Any]])

        // Expect user text plus function_call plus function_call_output plus
        // an injected user message carrying the image part.
        try #require(wireInput.count == 4)

        let outputMsg = wireInput[2]
        #expect((outputMsg["type"] as? String) == "function_call_output")
        #expect((outputMsg["call_id"] as? String) == callID)
        let outputText = try #require(outputMsg["output"] as? String)
        #expect(outputText.contains("\"screenshotDataURL\": \"[image attached]\""))
        #expect(!outputText.contains("/9j/4AAQSkZJRg=="))

        let injectedUserMsg = wireInput[3]
        #expect((injectedUserMsg["role"] as? String) == "user")
        let contentParts = try #require(injectedUserMsg["content"] as? [[String: Any]])
        try #require(contentParts.count == 2)
        #expect((contentParts[0]["type"] as? String) == "input_text")
        #expect((contentParts[1]["type"] as? String) == "input_image")
        #expect((contentParts[1]["image_url"] as? String) == "data:image/jpeg;base64,/9j/4AAQSkZJRg==")
    }

    @Test
    func `openAIResponsesRequestBody splits user message with inline data URL into text and input_image`() throws {
        let messages = [
            Message(role: .user, content: "Describe this image:\ndata:image/jpeg;base64,/9j/4AAQSkZJRg==")
        ]

        let bodyData = try openAIResponsesRequestBody(
            model: "qwen-3.6",
            messages: messages,
            tools: [],
            stream: true
        )

        let json = try JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
        let wireInput = try #require(json?["input"] as? [[String: Any]])
        try #require(wireInput.count == 1)

        let userMsg = wireInput[0]
        #expect((userMsg["role"] as? String) == "user")
        let contentParts = try #require(userMsg["content"] as? [[String: Any]])
        try #require(contentParts.count == 2)
        #expect((contentParts[0]["type"] as? String) == "input_text")
        #expect((contentParts[0]["text"] as? String) == "Describe this image:")
        #expect((contentParts[1]["type"] as? String) == "input_image")
        #expect((contentParts[1]["image_url"] as? String) == "data:image/jpeg;base64,/9j/4AAQSkZJRg==")
    }

    @Test
    func `openAIResponsesRequestBody preserves plain content when no images present`() throws {
        let messages = [
            Message(role: .user, content: "Hello world"),
            Message(role: .tool, content: #"{"result":"ok"}"#, toolCallID: "call_1")
        ]

        let bodyData = try openAIResponsesRequestBody(
            model: "gpt-4o",
            messages: messages,
            tools: [],
            stream: false
        )

        let json = try JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
        let wireInput = try #require(json?["input"] as? [[String: Any]])
        try #require(wireInput.count == 2)

        let userMsg = wireInput[0]
        #expect((userMsg["role"] as? String) == "user")
        let userParts = try #require(userMsg["content"] as? [[String: Any]])
        try #require(userParts.count == 1)
        #expect((userParts[0]["type"] as? String) == "input_text")
        #expect((userParts[0]["text"] as? String) == "Hello world")

        let outputMsg = wireInput[1]
        #expect((outputMsg["type"] as? String) == "function_call_output")
        #expect((outputMsg["output"] as? String) == #"{"result":"ok"}"#)
    }

    @Test
    func `Materialized user image produces clean text without imageDataBase64 or placeholder`() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("runeweaver-wire-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = MediaStore(rootURL: base.appendingPathComponent("media", isDirectory: true))
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="))
        let ref = try await store.store(data: png, fileName: "sunset.png", source: .chatAttachment)
        let downscaled = try #require(await store.downscaledDataURL(for: ref.id))

        let original = Message(role: .user, content: "Can you let me know what is in this image?", media: [ref])
        let materialized = await MediaMessageMaterializer.materialize(
            messages: [original],
            currentUserMessageID: original.id,
            store: store
        )

        // Chat Completions wire
        let chatData = try openAIChatRequestBody(model: "qwen-3.6", messages: materialized, tools: [], stream: true)
        let chatJSON = try #require(try JSONSerialization.jsonObject(with: chatData) as? [String: Any])
        let chatMessages = try #require(chatJSON["messages"] as? [[String: Any]])
        try #require(chatMessages.count == 1)
        let chatParts = try #require(chatMessages[0]["content"] as? [[String: Any]])
        try #require(chatParts.count == 2)
        let chatText = try #require(chatParts[0]["text"] as? String)
        #expect(chatText == "Can you let me know what is in this image?")
        #expect(!chatText.contains("imageDataBase64"))
        #expect(!chatText.contains("[image attached]"))
        let chatImg = try #require(chatParts[1]["image_url"] as? [String: Any])
        #expect((chatImg["url"] as? String) == downscaled)

        // Responses API wire
        let respData = try openAIResponsesRequestBody(model: "gpt-4o", messages: materialized, tools: [], stream: true)
        let respJSON = try #require(try JSONSerialization.jsonObject(with: respData) as? [String: Any])
        let respInput = try #require(respJSON["input"] as? [[String: Any]])
        try #require(respInput.count == 1)
        let respParts = try #require(respInput[0]["content"] as? [[String: Any]])
        try #require(respParts.count == 2)
        let respText = try #require(respParts[0]["text"] as? String)
        #expect(respText == "Can you let me know what is in this image?")
        #expect(!respText.contains("imageDataBase64"))
        #expect(!respText.contains("[image attached]"))
        #expect((respParts[1]["type"] as? String) == "input_image")
        #expect((respParts[1]["image_url"] as? String) == downscaled)
    }

    @Test
    func `Materialized tool bare data URL emits trimmed JSON and Image result caption`() throws {
        let callID = "call_present_1"
        let envelope = #"{"fileName":"photo.jpg","mediaID":"00000000-0000-0000-0000-000000000001","mimeType":"image/jpeg","sizeBytes":42}"#
        let dataURL = "data:image/jpeg;base64,/9j/4AAQSkZJRg=="
        let messages = [
            Message(role: .user, content: "Show me that photo"),
            Message(role: .assistant, content: ToolInput.placeholderContent(for: [
                ToolInput(toolName: "media.present_image", argumentsJSON: "{}", callID: callID)
            ])),
            Message(role: .tool, content: "\(envelope)\n\n\(dataURL)", toolCallID: callID)
        ]

        // Chat Completions wire
        let chatData = try openAIChatRequestBody(model: "qwen-3.6", messages: messages, tools: [], stream: true)
        let chatJSON = try #require(try JSONSerialization.jsonObject(with: chatData) as? [String: Any])
        let chatMessages = try #require(chatJSON["messages"] as? [[String: Any]])
        try #require(chatMessages.count == 4)
        let chatToolContent = try #require(chatMessages[2]["content"] as? String)
        #expect(chatToolContent == envelope)
        #expect(!chatToolContent.contains("[image attached]"))
        #expect(!chatToolContent.contains("data:image"))
        let chatInjectedParts = try #require(chatMessages[3]["content"] as? [[String: Any]])
        try #require(chatInjectedParts.count == 2)
        #expect((chatInjectedParts[0]["text"] as? String) == "Image result from tool:")
        let chatImg = try #require(chatInjectedParts[1]["image_url"] as? [String: Any])
        #expect((chatImg["url"] as? String) == dataURL)

        // Responses API wire
        let respData = try openAIResponsesRequestBody(model: "gpt-4o", messages: messages, tools: [], stream: true)
        let respJSON = try #require(try JSONSerialization.jsonObject(with: respData) as? [String: Any])
        let respInput = try #require(respJSON["input"] as? [[String: Any]])
        try #require(respInput.count == 4)
        let respOutput = try #require(respInput[2]["output"] as? String)
        #expect(respOutput == envelope)
        #expect(!respOutput.contains("[image attached]"))
        #expect(!respOutput.contains("data:image"))
        let respInjectedParts = try #require(respInput[3]["content"] as? [[String: Any]])
        try #require(respInjectedParts.count == 2)
        #expect((respInjectedParts[0]["text"] as? String) == "Image result from tool:")
        #expect((respInjectedParts[1]["type"] as? String) == "input_image")
        #expect((respInjectedParts[1]["image_url"] as? String) == dataURL)
    }
}
