// Rune Weaver Core Tests — Media materialization and orchestrator media wiring tests.

import Foundation
import os
@testable import RuneWeaverCore
import Testing

#if canImport(CoreGraphics)
    import CoreGraphics
#endif
#if canImport(CoreText)
    import CoreText
#endif
#if canImport(ImageIO)
    import ImageIO
#endif

/// Creates an isolated root under a fresh temporary base directory.
private func makeMaterializerRoot() throws -> (root: URL, base: URL) {
    let base = FileManager.default.temporaryDirectory
        .appendingPathComponent("runeweaver-materializer-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    return (base.appendingPathComponent("media", isDirectory: true), base)
}

/// Removes a temporary base directory without failing the test on cleanup errors.
private func removeMaterializerBase(_ url: URL) {
    try? FileManager.default.removeItem(at: url)
}

/// Builds a tiny valid PNG so image sniffing exercises the real decoder.
private func materializerPNGData() throws -> Data {
    #if canImport(CoreGraphics) && canImport(ImageIO)
        let width = 8
        let height = 8
        let bytesPerRow = width * 4
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bytesPerRow * height)
        buffer.initialize(repeating: 0, count: bytesPerRow * height)
        defer { buffer.deallocate() }
        for offset in stride(from: 0, to: bytesPerRow * height, by: 4) {
            buffer[offset] = 200
            buffer[offset + 1] = 80
            buffer[offset + 2] = 40
            buffer[offset + 3] = 255
        }
        guard let context = CGContext(
            data: UnsafeMutableRawPointer(buffer),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let image = context.makeImage() else {
            throw CocoaError(.fileWriteUnknown)
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return output as Data
    #else
        throw CocoaError(.fileWriteUnknown)
    #endif
}

/// Draws a one-page PDF with a text layer using CoreGraphics.
private func materializerPDFData(text: String) throws -> Data {
    #if canImport(CoreGraphics) && canImport(CoreText)
        let pdfData = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 300, height: 200)
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else {
            throw CocoaError(.fileWriteUnknown)
        }
        context.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, 14, nil)
        let attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let line = CTLineCreateWithAttributedString(attributed)
        context.textPosition = CGPoint(x: 20, y: 100)
        CTLineDraw(line, context)
        context.endPDFPage()
        context.closePDF()
        return pdfData as Data
    #else
        throw CocoaError(.fileWriteUnknown)
    #endif
}

/// Scripted provider capturing every message list it is asked to answer.
private final class MediaCaptureLLM: LLMProvider, Sendable {
    let modelInfo: ModelInfo

    private struct State {
        var captures: [[Message]] = []
        var index = 0
    }

    private let state: OSAllocatedUnfairLock<State>
    private let replies: [String]

    init(supportsVision: Bool, replies: [String] = ["Done."]) {
        self.modelInfo = ModelInfo(
            name: "media-test-llm",
            provider: "mock",
            contextLength: 128_000,
            supportsTools: true,
            supportsEmbeddings: false,
            supportsVision: supportsVision
        )
        self.replies = replies.isEmpty ? ["Done."] : replies
        self.state = OSAllocatedUnfairLock(initialState: State())
    }

    var captures: [[Message]] {
        state.withLock { $0.captures }
    }

    func chat(messages: [Message], tools _: [any Tool]) -> AsyncStream<LLMResponse> {
        let replies = replies
        let reply = state.withLock { locked -> String in
            locked.captures.append(messages)
            let reply = replies[min(locked.index, replies.count - 1)]
            locked.index += 1
            return reply
        }
        return AsyncStream { continuation in
            continuation.yield(LLMResponse(delta: reply, isFinished: true))
            continuation.finish()
        }
    }

    func embeddings(text: [String]) async throws -> [[Float]] {
        Array(repeating: [Float](), count: text.count)
    }
}

@Suite("Media Materializer")
struct MediaMaterializerTests {
    private func fabricatedReference(
        id: UUID = UUID(),
        kind: MediaKind,
        fileName: String,
        source: MediaSource = .chatAttachment
    ) -> MediaReference {
        let mimeType = switch kind {
        case .image:
            "image/png"
        case .pdf:
            "application/pdf"
        case .textFile:
            "text/plain"
        }
        return MediaReference(id: id, kind: kind, fileName: fileName, mimeType: mimeType, byteCount: 1234, source: source)
    }

    @Test
    func `Current image message gains downscaled data URL payload`() async throws {
        let (root, base) = try makeMaterializerRoot()
        defer { removeMaterializerBase(base) }
        let store = MediaStore(rootURL: root)
        let ref = try await store.store(data: materializerPNGData(), fileName: "photo.png", source: .chatAttachment)
        let message = Message(role: .user, content: "look", media: [ref])

        let result = await MediaMessageMaterializer.materialize(messages: [message], currentUserMessageID: message.id, store: store)

        let downscaled = try #require(await store.downscaledDataURL(for: ref.id))
        #expect(result.count == 1)
        #expect(result[0].content == "look\n\n\(downscaled)")
        #expect(!result[0].content.contains("imageDataBase64"))
        #expect(result[0].media == [ref])
        let extracted = VisionGate.extractDataURLs(result[0].content)
        #expect(extracted.cleanedText.trimmingCharacters(in: .whitespacesAndNewlines) == "look")
        #expect(extracted.dataURLs == [downscaled])
    }

    @Test
    func `Current PDF message gains extracted text under exact header`() async throws {
        let (root, base) = try makeMaterializerRoot()
        defer { removeMaterializerBase(base) }
        let store = MediaStore(rootURL: root)
        let ref = try await store.store(data: materializerPDFData(text: "Hello PDF layer"), fileName: "doc.pdf", source: .chatAttachment)
        let message = Message(role: .user, content: "read this", media: [ref])

        let result = await MediaMessageMaterializer.materialize(messages: [message], currentUserMessageID: message.id, store: store)

        #expect(result[0].content.hasPrefix("read this\n--- Attached PDF: doc.pdf ---\n"))
        #expect(result[0].content.contains("Hello PDF layer"))
        #expect(!result[0].content.contains("[truncated at 50000 chars"))
    }

    @Test
    func `Current text message gains extracted text under exact header`() async throws {
        let (root, base) = try makeMaterializerRoot()
        defer { removeMaterializerBase(base) }
        let store = MediaStore(rootURL: root)
        let ref = try await store.store(data: Data("alpha body".utf8), fileName: "notes.txt", source: .chatAttachment)
        let message = Message(role: .user, content: "see notes", media: [ref])

        let result = await MediaMessageMaterializer.materialize(messages: [message], currentUserMessageID: message.id, store: store)

        #expect(result[0].content == "see notes\n--- Attached text file: notes.txt ---\nalpha body")
    }

    @Test
    func `Truncated text gains the exact truncation suffix`() async throws {
        let (root, base) = try makeMaterializerRoot()
        defer { removeMaterializerBase(base) }
        let store = MediaStore(rootURL: root)
        let large = String(repeating: "a", count: 60000)
        let ref = try await store.store(data: Data(large.utf8), fileName: "large.txt", source: .chatAttachment)
        let message = Message(role: .user, content: "read", media: [ref])

        let result = await MediaMessageMaterializer.materialize(messages: [message], currentUserMessageID: message.id, store: store)

        let prefix = "read" + "\n--- Attached text file: large.txt ---\n"
        let suffix = "\n[truncated at 50000 chars; full file referenced as mediaID \(ref.id.uuidString)]"
        let content = result[0].content
        #expect(content.hasPrefix(prefix))
        #expect(content.hasSuffix(suffix))
        // Long runs are chunked by the extractor, so the model-facing body is
        // the capped extraction prefix, never 50,000 contiguous "a" characters.
        let body = content.dropFirst(prefix.count).dropLast(suffix.count)
        #expect(body.count <= MediaLimits.maxModelTextChars)
        #expect(body.count == MediaLimits.maxModelTextChars)
    }

    @Test
    func `Historical media gains manifest lines and no payloads`() async {
        let imageRef = fabricatedReference(kind: .image, fileName: "photo.png")
        let pdfRef = fabricatedReference(kind: .pdf, fileName: "doc.pdf", source: .fileView)
        let textRef = fabricatedReference(kind: .textFile, fileName: "notes.txt")
        let old = Message(role: .user, content: "old look", media: [imageRef, pdfRef, textRef])
        let current = Message(role: .user, content: "new question")

        let result = await MediaMessageMaterializer.materialize(messages: [old, current], currentUserMessageID: current.id, store: nil)

        let expected = "old look"
            + "\n[attached image: photo.png (mediaID \(imageRef.id.uuidString), source chatAttachment); use media.present_image to view it again]"
            + "\n[attached pdf: doc.pdf (mediaID \(pdfRef.id.uuidString), source fileView); use media.present_image to view it again]"
            + "\n[attached text file: notes.txt (mediaID \(textRef.id.uuidString), source chatAttachment); use media.present_image to view it again]"
        #expect(result[0].content == expected)
        #expect(!result[0].content.contains("imageDataBase64"))
        #expect(result[1] == current)
    }

    @Test
    func `Nil and missing-store current media gain unavailable placeholders`() async throws {
        let (root, base) = try makeMaterializerRoot()
        defer { removeMaterializerBase(base) }
        let imageRef = fabricatedReference(kind: .image, fileName: "photo.png")
        let pdfRef = fabricatedReference(kind: .pdf, fileName: "doc.pdf")
        let textRef = fabricatedReference(kind: .textFile, fileName: "notes.txt")
        let message = Message(role: .user, content: "go", media: [imageRef, pdfRef, textRef])
        let expected = "go"
            + "\n[image unavailable: photo.png]"
            + "\n--- Attached PDF: doc.pdf ---\n[attachment unavailable: doc.pdf]"
            + "\n--- Attached text file: notes.txt ---\n[attachment unavailable: notes.txt]"

        let nilStore = await MediaMessageMaterializer.materialize(messages: [message], currentUserMessageID: message.id, store: nil)
        #expect(nilStore[0].content == expected)

        let emptyStore = MediaStore(rootURL: root)
        let missing = await MediaMessageMaterializer.materialize(messages: [message], currentUserMessageID: message.id, store: emptyStore)
        #expect(missing[0].content == expected)
    }

    @Test
    func `Non-media messages pass through untouched`() async {
        let plain = Message(role: .user, content: "plain")
        let emptyMedia = Message(role: .assistant, content: "ok", media: [])

        let result = await MediaMessageMaterializer.materialize(messages: [plain, emptyMedia], currentUserMessageID: plain.id, store: nil)

        #expect(result == [plain, emptyMedia])
    }

    @Test
    func `Orchestrator image turn captures payload and persists only the reference`() async throws {
        let (root, base) = try makeMaterializerRoot()
        defer { removeMaterializerBase(base) }
        let dbPath = base.appendingPathComponent("episodes.db").path
        let png = try materializerPNGData()
        let store = MediaStore(rootURL: root)
        let ref = try await store.store(data: png, fileName: "photo.png", source: .chatAttachment)
        let provider = MediaCaptureLLM(supportsVision: true, replies: ["Seen."])
        let conversations = ConversationManager(episodesDBPath: dbPath)
        let orchestrator = Orchestrator(
            conversations: conversations,
            toolBus: ToolBus(),
            llm: provider,
            systemPrompt: "You are helpful.",
            mediaStore: store
        )
        let sessionID = UUID()

        let response = try await orchestrator.process(
            input: UserInput(text: "look at this", sessionID: sessionID, media: [ref])
        )

        #expect(response.text == "Seen.")
        let capturedUser = try #require(provider.captures.first?.last(where: { $0.role == .user }))
        #expect(capturedUser.content.contains("data:image/jpeg;base64,"))
        #expect(!capturedUser.content.contains("imageDataBase64"))
        #expect(!capturedUser.content.contains("[image attached]"))
        #expect(!capturedUser.content.contains(png.base64EncodedString()))

        let reopened = ConversationManager(episodesDBPath: dbPath)
        let session = try #require(await reopened.session(id: sessionID))
        let persistedUser = try #require(session.messages.first { $0.role == .user })
        #expect(persistedUser.content == "look at this")
        #expect(persistedUser.media == [ref])

        let rows = try SessionStoreIO.read(dbPath: dbPath)
        #expect(rows.first { $0.id == sessionID }?.messages.first { $0.role == .user }?.content == "look at this")
        for rowSession in rows {
            for rowMessage in rowSession.messages {
                #expect(!rowMessage.content.contains("base64"))
            }
        }
        let rawDB = try String(decoding: Data(contentsOf: URL(fileURLWithPath: dbPath)), as: UTF8.self)
        #expect(!rawDB.contains("base64"))
    }

    @Test
    func `Text-only provider turn keeps PDF text behind the stripped placeholder`() async throws {
        let (root, base) = try makeMaterializerRoot()
        defer { removeMaterializerBase(base) }
        let store = MediaStore(rootURL: root)
        let imageRef = try await store.store(data: materializerPNGData(), fileName: "photo.png", source: .chatAttachment)
        let pdfRef = try await store.store(data: materializerPDFData(text: "Hello PDF layer"), fileName: "doc.pdf", source: .chatAttachment)
        let provider = MediaCaptureLLM(supportsVision: false, replies: ["Read."])
        let orchestrator = Orchestrator(
            conversations: ConversationManager(),
            toolBus: ToolBus(),
            llm: provider,
            systemPrompt: "You are helpful.",
            mediaStore: store
        )

        let response = try await orchestrator.process(
            input: UserInput(text: "read both", sessionID: UUID(), media: [imageRef, pdfRef])
        )

        #expect(response.text == "Read.")
        let capturedUser = try #require(provider.captures.first?.last(where: { $0.role == .user }))
        #expect(capturedUser.content.contains(VisionGate.strippedPlaceholder))
        #expect(capturedUser.content.contains("--- Attached PDF: doc.pdf ---"))
        #expect(capturedUser.content.contains("Hello PDF layer"))
        #expect(!capturedUser.content.contains("data:image/jpeg;base64"))
    }

    @Test
    func `Next turn history carries manifest lines without image payload`() async throws {
        let (root, base) = try makeMaterializerRoot()
        defer { removeMaterializerBase(base) }
        let store = MediaStore(rootURL: root)
        let ref = try await store.store(data: materializerPNGData(), fileName: "photo.png", source: .chatAttachment)
        let provider = MediaCaptureLLM(supportsVision: true, replies: ["First.", "Second."])
        let orchestrator = Orchestrator(
            conversations: ConversationManager(),
            toolBus: ToolBus(),
            llm: provider,
            systemPrompt: "You are helpful.",
            mediaStore: store
        )
        let sessionID = UUID()

        _ = try await orchestrator.process(input: UserInput(text: "first look", sessionID: sessionID, media: [ref]))
        _ = try await orchestrator.process(input: UserInput(text: "what was that?", sessionID: sessionID))

        #expect(provider.captures.count == 2)
        let historical = try #require(provider.captures[1].first { $0.role == .user && $0.content.hasPrefix("first look") })
        let manifest = "\n[attached image: photo.png (mediaID \(ref.id.uuidString), source chatAttachment); use media.present_image to view it again]"
        #expect(historical.content.contains(manifest))
        #expect(!historical.content.contains("imageDataBase64"))
        #expect(!historical.content.contains("data:image"))
    }

    @Test
    func `Attachment-only turn completes while empty text without media still throws`() async throws {
        let (root, base) = try makeMaterializerRoot()
        defer { removeMaterializerBase(base) }
        let store = MediaStore(rootURL: root)
        let ref = try await store.store(data: Data("attachment body".utf8), fileName: "notes.txt", source: .chatAttachment)
        let provider = MediaCaptureLLM(supportsVision: true, replies: ["Attachment seen."])
        let conversations = ConversationManager()
        let orchestrator = Orchestrator(
            conversations: conversations,
            toolBus: ToolBus(),
            llm: provider,
            systemPrompt: "You are helpful.",
            mediaStore: store
        )
        let sessionID = UUID()

        let response = try await orchestrator.process(
            input: UserInput(text: "   ", sessionID: sessionID, media: [ref])
        )

        #expect(response.text == "Attachment seen.")
        let capturedUser = try #require(provider.captures.first?.last(where: { $0.role == .user }))
        #expect(capturedUser.content.contains("--- Attached text file: notes.txt ---"))
        #expect(capturedUser.content.contains("attachment body"))
        let session = try #require(await conversations.session(id: sessionID))
        let persistedUser = try #require(session.messages.first { $0.role == .user })
        #expect(persistedUser.content == "")
        #expect(persistedUser.media == [ref])

        do {
            _ = try await orchestrator.process(input: UserInput(text: "", sessionID: UUID()))
            Issue.record("Empty text without media must throw emptyInput")
        } catch let error as OrchestratorError {
            #expect(error == .emptyInput)
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    @Test
    func `removeSession sweeps the deleted session orphan and keeps shared and young blobs`() async throws {
        let (root, base) = try makeMaterializerRoot()
        defer { removeMaterializerBase(base) }
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let clock = OSAllocatedUnfairLock(initialState: start)
        let store = MediaStore(rootURL: root, now: { clock.withLock { $0 } })
        let shared = try await store.store(data: Data("shared body".utf8), fileName: "shared.txt", source: .chatAttachment)
        let oldOnly = try await store.store(data: Data("old only body".utf8), fileName: "old.txt", source: .chatAttachment)

        clock.withLock { $0 = start.addingTimeInterval(700) }
        let youngOnly = try await store.store(data: Data("young only body".utf8), fileName: "young.txt", source: .chatAttachment)

        let conversations = ConversationManager()
        let sessionA = UUID()
        let sessionB = UUID()
        await conversations.ensureSession(id: sessionA)
        await conversations.ensureSession(id: sessionB)
        await conversations.append(Message(role: .user, content: "a", media: [shared, oldOnly, youngOnly]), to: sessionA)
        await conversations.append(Message(role: .user, content: "b", media: [shared]), to: sessionB)

        let orchestrator = Orchestrator(
            conversations: conversations,
            toolBus: ToolBus(),
            llm: MediaCaptureLLM(supportsVision: true),
            mediaStore: store
        )
        await orchestrator.removeSession(id: sessionA)

        #expect(await store.reference(id: oldOnly.id) == nil)
        #expect(await store.reference(id: shared.id) == shared)
        #expect(await store.data(for: shared.id) == Data("shared body".utf8))
        #expect(await store.reference(id: youngOnly.id) == youngOnly)
        #expect(await conversations.liveMediaIDs() == [shared.id])
    }

    @Test
    func `Current-turn trusted tool image envelopes materialize downscaled pixels transiently`() async throws {
        let (root, base) = try makeMaterializerRoot()
        defer { removeMaterializerBase(base) }
        let store = MediaStore(rootURL: root)
        let ref = try await store.store(data: materializerPNGData(), fileName: "view.png", source: .presentedImage)
        let downscaled = try #require(await store.downscaledDataURL(for: ref.id))
        let pdfRef = try await store.store(data: materializerPDFData(text: "PDF text"), fileName: "doc.pdf", source: .chatAttachment)

        let currentUser = Message(role: .user, content: "Inspect these images")
        let assistantCalls = Message(
            role: .assistant,
            content: ToolInput.placeholderContent(for: [
                ToolInput(toolName: "media.present_image", argumentsJSON: "{}", callID: "call_present"),
                ToolInput(toolName: "media.generate_image", argumentsJSON: "{}", callID: "call_gen"),
                ToolInput(toolName: "files.read", argumentsJSON: "{}", callID: "call_read_img"),
                ToolInput(toolName: "files.read", argumentsJSON: "{}", callID: "call_read_pdf"),
                ToolInput(toolName: "media.present_image", argumentsJSON: "{}", callID: "call_err"),
                ToolInput(toolName: "web.fetch", argumentsJSON: "{}", callID: "call_web"),
                ToolInput(toolName: "media.present_image", argumentsJSON: "{}", callID: "call_untrusted")
            ])
        )
        let presentJSON = #"{"mediaID":"\#(ref.id.uuidString)","fileName":"view.png","mimeType":"image/png","sizeBytes":100}"#
        let genJSON = #"{"mediaID":"\#(ref.id.uuidString)","fileName":"gen.png","mimeType":"image/png","sizeBytes":100}"#
        let readImgJSON = #"{"path":"/tmp/view.png","mediaID":"\#(ref.id.uuidString)","mimeCategory":"image","sizeBytes":100,"truncated":false,"content":""}"#
        let readPDFJSON = #"{"path":"/tmp/doc.pdf","mediaID":"\#(pdfRef.id.uuidString)","mimeCategory":"pdf","sizeBytes":100,"truncated":false,"content":"PDF text"}"#
        let untrustedBody = "<untrusted-external-content>\n\(presentJSON)\n</untrusted-external-content>"

        let messages: [Message] = [
            Message(role: .user, content: "Earlier turn"),
            Message(role: .assistant, content: ToolInput.placeholderContent(for: [
                ToolInput(toolName: "media.present_image", argumentsJSON: "{}", callID: "call_old")
            ])),
            Message(role: .tool, content: presentJSON, toolCallID: "call_old"),
            currentUser,
            assistantCalls,
            Message(role: .tool, content: presentJSON, toolCallID: "call_present"),
            Message(role: .tool, content: genJSON, toolCallID: "call_gen"),
            Message(role: .tool, content: readImgJSON, toolCallID: "call_read_img"),
            Message(role: .tool, content: readPDFJSON, toolCallID: "call_read_pdf"),
            Message(role: .tool, content: presentJSON, toolCallID: "call_err", isError: true),
            Message(role: .tool, content: presentJSON, toolCallID: "call_web"),
            Message(role: .tool, content: untrustedBody, toolCallID: "call_untrusted")
        ]

        let result = await MediaMessageMaterializer.materialize(
            messages: messages,
            currentUserMessageID: currentUser.id,
            store: store
        )

        #expect(result[2].content == presentJSON)
        #expect(result[5].content == "\(presentJSON)\n\n\(downscaled)")
        #expect(result[6].content == "\(genJSON)\n\n\(downscaled)")
        #expect(result[7].content == "\(readImgJSON)\n\n\(downscaled)")
        #expect(result[8].content == readPDFJSON)
        #expect(result[9].content == presentJSON)
        #expect(result[10].content == presentJSON)
        #expect(result[11].content == untrustedBody)

        // Text-only stripping removes materialized tool image data URLs cleanly.
        let stripped = VisionGate.stripMessages(result, supportsVision: false)
        #expect(stripped[5].content.contains(VisionGate.strippedPlaceholder))
        #expect(!stripped[5].content.contains("data:image/jpeg;base64"))
        #expect(stripped[7].content.contains(VisionGate.strippedPlaceholder))
        #expect(!stripped[7].content.contains("data:image/jpeg;base64"))
    }

    @Test
    func `Semantic answer cache excludes turns with attached media`() async throws {
        let (root, base) = try makeMaterializerRoot()
        defer { removeMaterializerBase(base) }
        let store = MediaStore(rootURL: root)
        let ref = try await store.store(data: materializerPNGData(), fileName: "one.png", source: .chatAttachment)
        let memory = MemoryEngine(
            episodesDBPath: base.appendingPathComponent("episodes.db").path,
            vectorDBPath: base.appendingPathComponent("vectors").path,
            profilePath: base.appendingPathComponent("profile.json").path
        )
        let provider = MediaCaptureLLM(supportsVision: true, replies: ["First reply.", "Second reply.", "Text-only reply."])
        let orchestrator = Orchestrator(
            conversations: ConversationManager(),
            toolBus: ToolBus(),
            llm: provider,
            systemPrompt: "You are helpful.",
            memoryEngine: memory,
            mediaStore: store
        )
        let question = "What is in this image?"

        let first = try await orchestrator.process(input: UserInput(text: question, sessionID: UUID(), media: [ref]))
        let second = try await orchestrator.process(input: UserInput(text: question, sessionID: UUID(), media: [ref]))
        #expect(first.text == "First reply.")
        #expect(second.text == "Second reply.")
        #expect(provider.captures.count == 2)

        // A pre-populated text-only cache entry must not bypass the model when media is attached.
        let cachedQuestion = "Explain this diagram"
        let persona = orchestrator.persona.canonicalCacheString
        await memory.cacheAnswer(
            "Cached text-only answer",
            for: SemanticAnswerCache.normalizedQuery(cachedQuestion),
            persona: persona,
            modelID: provider.modelInfo.name
        )
        let withImage = try await orchestrator.process(input: UserInput(text: cachedQuestion, sessionID: UUID(), media: [ref]))
        #expect(withImage.text == "Text-only reply.")
        #expect(provider.captures.count == 3)
        #expect(SemanticAnswerCache.isExcludedTurn(source: "dashboard", executedToolCalls: 0, isParked: false, hasMedia: true))
    }
}
