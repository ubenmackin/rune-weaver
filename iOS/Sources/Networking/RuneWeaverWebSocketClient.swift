// Rune Weaver iOS — Bidirectional auto-reconnecting WebSocket client.

import Foundation
import OSLog

private let wsLogger = Logger(subsystem: "com.volcrypt.RuneWeaver", category: "WebSocket")

enum RWWebSocketError: Error, LocalizedError, Sendable {
    case notConnected
    case encodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .notConnected:
            "Not connected to your Mac over VPN."
        case let .encodingFailed(detail):
            "Could not encode WebSocket message: \(detail)"
        }
    }
}

actor RuneWeaverWebSocketClient {
    private var task: URLSessionWebSocketTask?
    private var loopTask: Task<Void, Never>?
    private var isStopped = true
    private var isConnected = false
    private let encoder = JSONEncoder()

    func start(
        payload: PairingPayload,
        onEvent: @escaping @Sendable (WSIncomingEvent) async -> Void
    ) {
        stop()
        isStopped = false
        loopTask = Task { [weak self] in
            var delay: TimeInterval = 1.5
            while !Task.isCancelled {
                guard let self, await !self.isStopped else { break }
                let didConnect = await self.runConnection(payload: payload, onEvent: onEvent)
                if didConnect { delay = 1.5 }
                guard !Task.isCancelled, await !self.isStopped else { break }
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                delay = min(15, delay * 1.8)
            }
        }
    }

    func stop() {
        isStopped = true
        isConnected = false
        loopTask?.cancel()
        loopTask = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }

    func sendChat(_ message: WSChatOutboundDTO) async throws {
        try await sendEncodable(message)
    }

    func sendCancel(sessionID: UUID?) async throws {
        try await sendEncodable(WSCancelOutboundDTO(sessionID: sessionID))
    }

    func sendVoiceStop(sessionID: UUID?) async throws {
        try await sendEncodable(WSVoiceStopOutboundDTO(sessionID: sessionID))
    }

    private func sendEncodable(_ value: some Encodable) async throws {
        guard isConnected, let task else {
            throw RWWebSocketError.notConnected
        }
        let data: Data
        do {
            data = try encoder.encode(value)
        } catch {
            wsLogger.error("WebSocket message encoding failed: \(error.localizedDescription, privacy: .public)")
            throw RWWebSocketError.encodingFailed(error.localizedDescription)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw RWWebSocketError.encodingFailed("UTF-8 conversion failed.")
        }
        try await task.send(.string(text))
    }

    private func runConnection(
        payload: PairingPayload,
        onEvent: @escaping @Sendable (WSIncomingEvent) async -> Void
    ) async -> Bool {
        guard var components = URLComponents(url: payload.serverURL.appendingPathComponent("ws"), resolvingAgainstBaseURL: false) else {
            return false
        }
        components.scheme = payload.serverURL.scheme?.lowercased() == "https" ? "wss" : "ws"
        guard let wsURL = components.url else { return false }

        var request = URLRequest(url: wsURL)
        request.setValue("Bearer \(payload.token)", forHTTPHeaderField: "Authorization")
        let wsTask = URLSession.shared.webSocketTask(with: request)
        self.task = wsTask
        wsTask.resume()
        isConnected = true
        await onEvent(.connected)

        while !Task.isCancelled, !isStopped {
            do {
                let message = try await wsTask.receive()
                if case let .string(text) = message,
                   let event = WSIncomingEvent.parse(frameText: text)
                {
                    await onEvent(event)
                }
            } catch {
                if !Task.isCancelled, !isStopped {
                    wsLogger.warning("WebSocket receive loop closed with error: \(error.localizedDescription, privacy: .public)")
                }
                break
            }
        }
        isConnected = false
        wsTask.cancel(with: .goingAway, reason: nil)
        await onEvent(.disconnected)
        return true
    }
}
