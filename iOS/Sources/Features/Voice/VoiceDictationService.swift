// Rune Weaver iOS — On-device Speech dictation (requiresOnDeviceRecognition) + Mac audio recorder.

import AVFoundation
import Foundation
import Speech

enum VoiceDictationStartResult: Sendable, Equatable {
    case started
    case unavailable(String)
    case cancelled
}

/// Injection seam so `ChatStore` voice flows can run against fakes in tests.
@MainActor
protocol VoiceDictationControlling: AnyObject {
    func start(
        onTranscript: @escaping @MainActor (String) -> Void,
        onLevel: @escaping @MainActor (CGFloat) -> Void,
        onError: @escaping @MainActor (String) -> Void
    ) async -> VoiceDictationStartResult

    @discardableResult
    func stop() -> String
}

/// Injection seam so `ChatStore` voice flows can run against fakes in tests.
@MainActor
protocol VoiceAudioRecordingControlling: AnyObject {
    func start(onLevel: @escaping @MainActor (CGFloat) -> Void) async -> VoiceDictationStartResult
    func stopAndReadData() async throws -> Data
    func stopAndDiscard()
}

/// Nonisolated helpers so Objective-C completion blocks never inherit `@MainActor` isolation in Swift 6.
enum VoiceDictationHelpers {
    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
            true
        #else
            false
        #endif
    }

    nonisolated static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current != .notDetermined {
            return current
        }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    nonisolated static func requestRecordPermission() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            true
        case .denied:
            false
        case .undetermined:
            await AVAudioApplication.requestRecordPermission()
        @unknown default:
            await AVAudioApplication.requestRecordPermission()
        }
    }

    nonisolated static func isValidInputFormat(sampleRate: Double, channelCount: AVAudioChannelCount) -> Bool {
        sampleRate > 0 && channelCount > 0
    }

    nonisolated static func isValidInputFormat(_ format: AVAudioFormat) -> Bool {
        isValidInputFormat(sampleRate: format.sampleRate, channelCount: format.channelCount)
    }

    nonisolated static func installAudioTap(
        on inputNode: AVAudioInputNode,
        format: AVAudioFormat,
        bufferContinuation: AsyncStream<AVReadOnlyAudioPCMBuffer>.Continuation
    ) throws {
        try inputNode.installAudioTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            bufferContinuation.yield(buffer)
        }
    }

    nonisolated static func makeRecognitionTask(
        recognizer: SFSpeechRecognizer,
        request: SFSpeechAudioBufferRecognitionRequest,
        onEvent: @escaping @Sendable (String?, String?) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            onEvent(result?.bestTranscription.formattedString, error?.localizedDescription)
        }
    }

    nonisolated static func rmsLevel(from buffer: AVAudioPCMBuffer) -> CGFloat {
        guard let channelData = buffer.floatChannelData?[0] else { return 0 }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in 0 ..< frameLength {
            let sample = channelData[index]
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(frameLength))
        return CGFloat(min(1, max(0, rms * 6)))
    }
}

/// Background actor owning blocking `AVAudioSession`, `AVAudioEngine`, and `SFSpeechRecognizer` work.
private actor OnDeviceSpeechEngine {
    private var currentSessionID: UUID?
    private var recognizer: SFSpeechRecognizer?
    private var audioEngine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var bufferTask: Task<Void, Never>?
    private var bufferContinuation: AsyncStream<AVReadOnlyAudioPCMBuffer>.Continuation?
    private var lastLevelEmit: ContinuousClock.Instant?

    func start(
        sessionID: UUID,
        onTranscript: @escaping @Sendable (String) -> Void,
        onLevel: @escaping @Sendable (CGFloat) -> Void,
        onError: @escaping @Sendable (String) -> Void
    ) -> VoiceDictationStartResult {
        stopLocked(deactivateSession: false)

        guard let recognizer = SFSpeechRecognizer() else {
            return .unavailable("Speech recognition is unavailable for this locale.")
        }
        guard recognizer.supportsOnDeviceRecognition else {
            return .unavailable("On-device speech model unavailable for this locale.")
        }
        guard recognizer.isAvailable else {
            return .unavailable("Speech recognition is temporarily unavailable.")
        }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            return .unavailable("Could not configure audio session.")
        }

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true
        req.shouldReportPartialResults = true

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard VoiceDictationHelpers.isValidInputFormat(format) else {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            return .unavailable("Microphone input format is currently unavailable.")
        }

        let (bufferStream, continuation) = AsyncStream.makeStream(
            of: AVReadOnlyAudioPCMBuffer.self,
            bufferingPolicy: .bufferingOldest(64)
        )

        self.currentSessionID = sessionID
        self.recognizer = recognizer
        self.request = req
        self.audioEngine = engine
        self.bufferContinuation = continuation
        self.lastLevelEmit = nil

        bufferTask = Task { [weak self] in
            for await readOnlyBuffer in bufferStream {
                guard !Task.isCancelled, let self else { break }
                await self.processAudioBuffer(readOnlyBuffer, sessionID: sessionID, onLevel: onLevel)
            }
        }

        do {
            try VoiceDictationHelpers.installAudioTap(
                on: inputNode,
                format: format,
                bufferContinuation: continuation
            )
            engine.prepare()
            try engine.start()
        } catch {
            stopLocked(deactivateSession: true)
            return .unavailable("Could not start microphone engine.")
        }

        task = VoiceDictationHelpers.makeRecognitionTask(
            recognizer: recognizer,
            request: req
        ) { [weak self] text, errText in
            Task {
                await self?.handleRecognitionEvent(
                    sessionID: sessionID,
                    text: text,
                    errorText: errText,
                    onTranscript: onTranscript,
                    onError: onError
                )
            }
        }
        return .started
    }

    func stop(sessionID: UUID) {
        guard currentSessionID == sessionID else { return }
        stopLocked(deactivateSession: true)
    }

    private func processAudioBuffer(
        _ readOnlyBuffer: AVReadOnlyAudioPCMBuffer,
        sessionID: UUID,
        onLevel: @escaping @Sendable (CGFloat) -> Void
    ) {
        guard currentSessionID == sessionID, let request, readOnlyBuffer.frameLength > 0 else { return }
        let pcmBuffer = AVAudioPCMBuffer(copying: readOnlyBuffer)
        request.append(pcmBuffer)
        let now = ContinuousClock.now
        if let last = lastLevelEmit, now - last < .milliseconds(50) {
            return
        }
        lastLevelEmit = now
        onLevel(VoiceDictationHelpers.rmsLevel(from: pcmBuffer))
    }

    private func handleRecognitionEvent(
        sessionID: UUID,
        text: String?,
        errorText: String?,
        onTranscript: @escaping @Sendable (String) -> Void,
        onError: @escaping @Sendable (String) -> Void
    ) {
        guard currentSessionID == sessionID else { return }
        if let text {
            onTranscript(text)
        }
        if let errorText {
            stopLocked(deactivateSession: true)
            onError(errorText)
        }
    }

    private func stopLocked(deactivateSession: Bool) {
        // Clear session ID first so stale cancellation callbacks from `task?.cancel()` are ignored.
        currentSessionID = nil
        lastLevelEmit = nil
        bufferTask?.cancel()
        bufferTask = nil
        bufferContinuation?.finish()
        bufferContinuation = nil
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        audioEngine = nil
        recognizer = nil
        if deactivateSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

/// Strictly on-device Apple Speech recognizer emitting live partial transcripts and input level.
@MainActor
final class OnDeviceSpeechRecognizer: VoiceDictationControlling {
    private let engine = OnDeviceSpeechEngine()
    private var activeSessionID: UUID?
    private(set) var latestTranscript = ""

    var isSupported: Bool {
        if VoiceDictationHelpers.isSimulator { return false }
        guard let rec = SFSpeechRecognizer() else { return false }
        return rec.supportsOnDeviceRecognition
    }

    func requestAuthorization() async -> Bool {
        let speechStatus = await VoiceDictationHelpers.requestSpeechAuthorization()
        guard speechStatus == .authorized else { return false }
        return await VoiceDictationHelpers.requestRecordPermission()
    }

    func start(
        onTranscript: @escaping @MainActor (String) -> Void,
        onLevel: @escaping @MainActor (CGFloat) -> Void,
        onError: @escaping @MainActor (String) -> Void
    ) async -> VoiceDictationStartResult {
        if VoiceDictationHelpers.isSimulator {
            return .unavailable("On-device dictation is unavailable in the Simulator.")
        }

        let sessionID = UUID()
        activeSessionID = sessionID
        latestTranscript = ""

        let authorized = await requestAuthorization()
        guard activeSessionID == sessionID else {
            return .cancelled
        }
        guard authorized else {
            activeSessionID = nil
            return .unavailable("Allow Microphone and Speech Recognition access in Settings.")
        }

        let result = await engine.start(
            sessionID: sessionID,
            onTranscript: { [weak self] text in
                Task { @MainActor [weak self] in
                    guard let self, self.activeSessionID == sessionID else { return }
                    self.latestTranscript = text
                    onTranscript(text)
                }
            },
            onLevel: { [weak self] level in
                Task { @MainActor [weak self] in
                    guard let self, self.activeSessionID == sessionID else { return }
                    onLevel(level)
                }
            },
            onError: { [weak self] message in
                Task { @MainActor [weak self] in
                    guard let self, self.activeSessionID == sessionID else { return }
                    self.activeSessionID = nil
                    onError(message)
                }
            }
        )

        guard activeSessionID == sessionID else {
            await engine.stop(sessionID: sessionID)
            return .cancelled
        }
        if result != .started {
            activeSessionID = nil
        }
        return result
    }

    @discardableResult
    func stop() -> String {
        let final = latestTranscript
        let sessionID = activeSessionID
        activeSessionID = nil
        if let sessionID {
            Task {
                await engine.stop(sessionID: sessionID)
            }
        }
        return final
    }
}

enum VoiceAudioRecorderError: Error, LocalizedError, Sendable {
    case noRecording

    var errorDescription: String? {
        switch self {
        case .noRecording:
            "No audio recording available."
        }
    }
}

/// Background actor owning blocking `AVAudioSession`, `AVAudioRecorder`, and file I/O work.
private actor VoiceAudioRecorderEngine {
    private var currentSessionID: UUID?
    private var recorder: AVAudioRecorder?
    private var meterTask: Task<Void, Never>?
    private var outputURL: URL?

    func start(
        sessionID: UUID,
        onLevel: @escaping @Sendable (CGFloat) -> Void
    ) -> VoiceDictationStartResult {
        stopLocked(discardFile: true, deactivateSession: false)

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
        } catch {
            return .unavailable("Could not configure audio session.")
        }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rw-voice-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        do {
            let rec = try AVAudioRecorder(url: url, settings: settings)
            rec.isMeteringEnabled = true
            guard rec.prepareToRecord(), rec.record() else {
                try? FileManager.default.removeItem(at: url)
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
                return .unavailable("Could not start audio recorder.")
            }
            self.currentSessionID = sessionID
            self.recorder = rec
            self.outputURL = url
            meterTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self, let normalized = await self.readMeterLevel(sessionID: sessionID) else { break }
                    onLevel(normalized)
                    try? await Task.sleep(for: .milliseconds(80))
                }
            }
            return .started
        } catch {
            try? FileManager.default.removeItem(at: url)
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            return .unavailable("Could not start audio recorder.")
        }
    }

    func stopAndReadData(sessionID: UUID) throws -> Data {
        guard currentSessionID == sessionID else { throw VoiceAudioRecorderError.noRecording }
        let url = outputURL
        stopLocked(discardFile: false, deactivateSession: true)
        guard let url else { throw VoiceAudioRecorderError.noRecording }
        defer { try? FileManager.default.removeItem(at: url) }
        return try Data(contentsOf: url)
    }

    func stopAndDiscard(sessionID: UUID) {
        guard currentSessionID == sessionID else { return }
        stopLocked(discardFile: true, deactivateSession: true)
    }

    private func readMeterLevel(sessionID: UUID) -> CGFloat? {
        guard currentSessionID == sessionID, let active = recorder, active.isRecording else { return nil }
        active.updateMeters()
        let decibels = active.averagePower(forChannel: 0)
        return CGFloat(min(1, max(0, (decibels + 50) / 50)))
    }

    private func stopLocked(discardFile: Bool, deactivateSession: Bool) {
        currentSessionID = nil
        meterTask?.cancel()
        meterTask = nil
        recorder?.stop()
        recorder = nil
        if let url = outputURL {
            if discardFile {
                try? FileManager.default.removeItem(at: url)
            }
            outputURL = nil
        }
        if deactivateSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

/// Records compact `.m4a` audio clips for Mac Whisper transcription (`POST /voice/transcribe`).
@MainActor
final class VoiceAudioRecorder: VoiceAudioRecordingControlling {
    private let engine = VoiceAudioRecorderEngine()
    private var activeSessionID: UUID?

    func start(onLevel: @escaping @MainActor (CGFloat) -> Void) async -> VoiceDictationStartResult {
        if VoiceDictationHelpers.isSimulator {
            return .unavailable("Microphone recording is unavailable in the Simulator.")
        }

        let sessionID = UUID()
        activeSessionID = sessionID

        let allowed = await VoiceDictationHelpers.requestRecordPermission()
        guard activeSessionID == sessionID else {
            return .cancelled
        }
        guard allowed else {
            activeSessionID = nil
            return .unavailable("Allow Microphone access in Settings.")
        }

        let result = await engine.start(sessionID: sessionID) { [weak self] level in
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionID == sessionID else { return }
                onLevel(level)
            }
        }

        guard activeSessionID == sessionID else {
            await engine.stopAndDiscard(sessionID: sessionID)
            return .cancelled
        }
        if result != .started {
            activeSessionID = nil
        }
        return result
    }

    func stopAndReadData() async throws -> Data {
        guard let sessionID = activeSessionID else { throw VoiceAudioRecorderError.noRecording }
        activeSessionID = nil
        return try await engine.stopAndReadData(sessionID: sessionID)
    }

    func stopAndDiscard() {
        let sessionID = activeSessionID
        activeSessionID = nil
        if let sessionID {
            Task {
                await engine.stopAndDiscard(sessionID: sessionID)
            }
        }
    }
}
