// Rune Weaver iOS — Tests for Chat/Media/Voice DTOs, WS frames, and MarkdownSanitizer.

import Foundation
@testable import RuneWeaveriOS
import Testing

struct ChatDTOAndWSFrameTests {
    @Test
    func `Decodes SessionsResponseDTO with both ISO-8601 and epoch dates`() throws {
        let sessionID = UUID()
        let spaceID = UUID()
        let json = """
        {
          "sessions": [
            {
              "id": "\(sessionID.uuidString)",
              "title": "Disney Planning",
              "messageCount": 4,
              "createdAt": "2026-12-31T10:00:00Z",
              "updatedAt": 1798711200.0,
              "source": "ios",
              "spaceId": "\(spaceID.uuidString)",
              "isArchived": false
            }
          ],
          "count": 1
        }
        """
        let decoded = try FlexibleDateDecoder.makeJSONDecoder().decode(SessionsResponseDTO.self, from: Data(json.utf8))
        #expect(decoded.count == 1)
        #expect(decoded.sessions.first?.id == sessionID)
        #expect(decoded.sessions.first?.spaceId == spaceID)
    }

    @Test
    func `Decodes active sessions and details when isArchived is omitted by server`() throws {
        let sessionID = UUID()
        let messageID = UUID()
        let listJSON = """
        {
          "sessions": [
            {
              "id": "\(sessionID.uuidString)",
              "title": "Active Chat",
              "messageCount": 2,
              "createdAt": "2026-12-31T10:00:00Z",
              "updatedAt": "2026-12-31T10:05:00Z"
            }
          ],
          "count": 1
        }
        """
        let list = try FlexibleDateDecoder.makeJSONDecoder().decode(SessionsResponseDTO.self, from: Data(listJSON.utf8))
        #expect(list.sessions.first?.id == sessionID)
        #expect(list.sessions.first?.isArchived == false)

        let detailJSON = """
        {
          "id": "\(sessionID.uuidString)",
          "title": "Active Chat",
          "messages": [
            {
              "id": "\(messageID.uuidString)",
              "role": "user",
              "content": "Hi Weaver",
              "createdAt": "2026-12-31T10:00:00Z"
            }
          ],
          "createdAt": "2026-12-31T10:00:00Z",
          "updatedAt": "2026-12-31T10:05:00Z"
        }
        """
        let detail = try FlexibleDateDecoder.makeJSONDecoder().decode(ConversationSessionDTO.self, from: Data(detailJSON.utf8))
        #expect(detail.id == sessionID)
        #expect(detail.isArchived == false)
        #expect(detail.messages.first?.id == messageID)
    }

    @Test
    func `Parses streaming chat and voice WebSocket frames`() {
        let sid = UUID()
        let tid = UUID()

        let delta = WSIncomingEvent.parse(frameText: #"{"type":"delta","delta":"Hello ","sessionID":"\#(sid.uuidString)"}"#)
        #expect(delta == .chat(.delta(sessionID: sid, text: "Hello ")))

        let reasoning = WSIncomingEvent.parse(frameText: #"{"type":"reasoning_delta","delta":"Think","sessionID":"\#(sid.uuidString)"}"#)
        #expect(reasoning == .chat(.reasoningDelta(sessionID: sid, text: "Think")))

        let start = WSIncomingEvent.parse(
            frameText: #"{"type":"tool_start","toolName":"email.search","callID":"c1","argumentsJSON":"{}","sessionID":"\#(sid.uuidString)"}"#
        )
        if case let .chat(.toolStart(parsedSID, action)) = start {
            #expect(parsedSID == sid)
            #expect(action.toolName == "email.search")
            #expect(action.callID == "c1")
        } else {
            Issue.record("Expected tool_start event")
        }

        let end = WSIncomingEvent.parse(
            frameText: #"{"type":"tool_end","toolName":"email.search","callID":"c1","result":{"output":"ok","isError":false},"sessionID":"\#(sid.uuidString)"}"#
        )
        if case let .chat(.toolEnd(_, action)) = end {
            #expect(action.result?.output == "ok")
        } else {
            Issue.record("Expected tool_end event")
        }

        let done = WSIncomingEvent.parse(frameText: #"{"type":"done","text":"Complete","sessionID":"\#(sid.uuidString)","isParked":false}"#)
        if case let .chat(.done(frame)) = done {
            #expect(frame.text == "Complete")
            #expect(frame.sessionID == sid)
        } else {
            Issue.record("Expected done event")
        }

        let voice = WSIncomingEvent.parse(
            frameText: #"{"type":"voice_audio_chunk","sessionID":"\#(sid.uuidString)","turnID":"\#(tid.uuidString)","sequence":0,"audioBase64":"AAAA","isFinal":true}"#
        )
        if case let .chat(.voiceAudioChunk(chunk)) = voice {
            #expect(chunk.sequence == 0)
            #expect(chunk.audioBase64 == "AAAA")
        } else {
            Issue.record("Expected voice_audio_chunk event")
        }
    }

    @Test
    func `MarkdownSanitizer normalizes informal GFM tables and filters URL schemes`() throws {
        let informal = """
        | A | B | C |
        |---|---|
        | 1 | 2 | 3 |
        """
        let normalized = MarkdownSanitizer.normalize(informal)
        #expect(normalized.contains("| --- | --- | --- |"))

        #expect(try MarkdownSanitizer.isSafeExternalURL(#require(URL(string: "https://apple.com"))))
        #expect(try MarkdownSanitizer.isSafeExternalURL(#require(URL(string: "http://10.0.0.2:8080"))))
        #expect(try MarkdownSanitizer.isSafeExternalURL(#require(URL(string: "mailto:hi@example.com"))))
        #expect(try !MarkdownSanitizer.isSafeExternalURL(#require(URL(string: "javascript:alert(1)"))))
        #expect(try !MarkdownSanitizer.isSafeExternalURL(#require(URL(string: "data:text/html,hi"))))
    }

    @Test
    func `PermissionRequestDTO decodes question.ask arguments with typed DTO and handles malformed JSON`() {
        let valid = PermissionRequestDTO(
            id: UUID(),
            toolName: "question.ask",
            description: "Fallback prompt",
            input: ToolInputDTO(
                callID: "q1",
                toolName: "question.ask",
                argumentsJSON: #"{"question":"Which branch?","options":["main","develop"]}"#
            ),
            suggestedDurations: nil,
            sessionID: nil,
            intent: nil,
            assessment: nil,
            egressHost: nil,
            displayTarget: nil,
            sandboxSummary: nil
        )
        #expect(valid.questionPrompt == "Which branch?")
        #expect(valid.questionOptions == ["main", "develop"])

        let malformed = PermissionRequestDTO(
            id: UUID(),
            toolName: "question.ask",
            description: "Fallback prompt",
            input: ToolInputDTO(callID: "q2", toolName: "question.ask", argumentsJSON: "{not valid json"),
            suggestedDurations: nil,
            sessionID: nil,
            intent: nil,
            assessment: nil,
            egressHost: nil,
            displayTarget: nil,
            sandboxSummary: nil
        )
        #expect(malformed.questionPrompt == "Fallback prompt")
        #expect(malformed.questionOptions.isEmpty)
    }
}
