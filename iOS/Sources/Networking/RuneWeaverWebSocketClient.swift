// Rune Weaver iOS — Auto-reconnecting WebSocket event listener.

import Foundation

actor RuneWeaverWebSocketClient {
    private var task: URLSessionWebSocketTask?
    private var loopTask: Task<Void, Never>?
    private var isStopped = true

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
        loopTask?.cancel()
        loopTask = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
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
                break
            }
        }
        wsTask.cancel(with: .goingAway, reason: nil)
        await onEvent(.disconnected)
        return true
    }
}
