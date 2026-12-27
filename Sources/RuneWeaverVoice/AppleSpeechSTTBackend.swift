// Rune Weaver Voice — On-device Apple Speech.framework STT backend.

import Foundation
import os
#if canImport(Speech)
    import Speech
#endif

/// Transcribes audio strictly on-device via macOS `Speech.framework`.
public struct AppleSpeechSTTBackend: STTBackend, Sendable {
    public let providerID = "apple"

    public init() {}

    /// Current macOS Speech Recognition TCC authorization state label.
    public static func permissionStatusLabel() -> String {
        #if canImport(Speech)
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized: "granted"
            case .denied, .restricted: "denied"
            case .notDetermined: "notDetermined"
            @unknown default: "denied"
            }
        #else
            "unavailable"
        #endif
    }

    public func isAvailable() async -> Bool {
        #if canImport(Speech)
            guard SFSpeechRecognizer.authorizationStatus() == .authorized, let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
                return false
            }
            return recognizer.supportsOnDeviceRecognition
        #else
            return false
        #endif
    }

    public func transcribe(wavURL: URL, model _: String, language: String) async throws -> String {
        #if canImport(Speech)
            let status = SFSpeechRecognizer.authorizationStatus()
            guard status == .authorized else {
                throw VoiceEngineError.sttUnavailable(
                    "Speech Recognition permission is not granted. Enable it in System Settings → Privacy & Security → Speech Recognition."
                )
            }
            let runner = SpeechRequestRunner()
            return try await withTaskCancellationHandler {
                try await runner.recognize(url: wavURL, language: language)
            } onCancel: {
                Task { await runner.cancel() }
            }
        #else
            throw VoiceEngineError.sttUnavailable("Apple Speech framework is unavailable on this platform.")
        #endif
    }
}

#if canImport(Speech)
    private actor SpeechRequestRunner {
        private var task: SFSpeechRecognitionTask?
        private var cancelled = false

        func recognize(url: URL, language: String) async throws -> String {
            try Task.checkCancellation()
            let locale: Locale? = (language == "auto" || language.isEmpty) ? nil : Locale(identifier: language)
            let recognizer = locale.flatMap { SFSpeechRecognizer(locale: $0) } ?? SFSpeechRecognizer()
            guard let recognizer, recognizer.isAvailable else {
                throw VoiceEngineError.sttUnavailable("Apple Speech recognizer is currently unavailable.")
            }
            guard recognizer.supportsOnDeviceRecognition else {
                throw VoiceEngineError.sttUnavailable("On-device Apple Speech recognition is not available for the selected language.")
            }
            return try await withCheckedThrowingContinuation { continuation in
                let didResume = OSAllocatedUnfairLock(initialState: false)
                let resume: @Sendable (Result<String, Error>) -> Void = { result in
                    let alreadyDone = didResume.withLock { flag -> Bool in
                        if flag { return true }
                        flag = true
                        return false
                    }
                    guard !alreadyDone else { return }
                    switch result {
                    case let .success(text): continuation.resume(returning: text)
                    case let .failure(error): continuation.resume(throwing: error)
                    }
                }
                let request = SFSpeechURLRecognitionRequest(url: url)
                request.shouldReportPartialResults = false
                // Enforce strict local-only recognition so audio never leaves the Mac.
                request.requiresOnDeviceRecognition = true
                let activeTask = recognizer.recognitionTask(with: request) { result, error in
                    if Task.isCancelled {
                        resume(.failure(CancellationError()))
                        return
                    }
                    if error != nil {
                        resume(.failure(VoiceEngineError.transcriptionFailed("Apple Speech failed.")))
                        return
                    }
                    if let result, result.isFinal {
                        resume(.success(result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)))
                    }
                }
                task = activeTask
                if cancelled || Task.isCancelled {
                    activeTask.cancel()
                }
            }
        }

        func cancel() {
            cancelled = true
            task?.cancel()
        }
    }
#endif
