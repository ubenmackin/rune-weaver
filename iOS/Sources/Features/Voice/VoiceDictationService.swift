// Rune Weaver iOS — On-device Speech dictation (requiresOnDeviceRecognition) + Mac audio recorder.

import AVFoundation
import Foundation
import Speech

enum VoiceDictationStartResult: Sendable {
    case started
    case unavailable(String)
}

/// Strictly on-device Apple Speech recognizer emitting live partial transcripts and input level.
@MainActor
final class OnDeviceSpeechRecognizer {
    private var recognizer: SFSpeechRecognizer?
    private var audioEngine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var bufferTask: Task<Void, Never>?
    private var bufferContinuation: AsyncStream<AVReadOnlyAudioPCMBuffer>.Continuation?
    private(set) var latestTranscript = ""

    var isSupported: Bool {
        #if targetEnvironment(simulator)
            return false
        #else
            guard let rec = SFSpeechRecognizer() else { return false }
            return rec.supportsOnDeviceRecognition
        #endif
    }

    func requestAuthorization() async -> Bool {
        let speechStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard speechStatus == .authorized else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    func start(
        onTranscript: @escaping @MainActor (String) -> Void,
        onLevel: @escaping @MainActor (CGFloat) -> Void,
        onError: @escaping @MainActor (String) -> Void
    ) async -> VoiceDictationStartResult {
        #if targetEnvironment(simulator)
            return .unavailable("On-device dictation is unavailable in the Simulator.")
        #else
            let authorized = await requestAuthorization()
            guard authorized else {
                return .unavailable("Allow Microphone and Speech Recognition access in Settings.")
            }
            guard let recognizer = SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition else {
                return .unavailable("On-device speech model unavailable for this locale.")
            }

            stop()
            latestTranscript = ""
            self.recognizer = recognizer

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
            self.request = req

            let engine = AVAudioEngine()
            let inputNode = engine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            let (bufferStream, continuation) = AsyncStream.makeStream(of: AVReadOnlyAudioPCMBuffer.self)
            self.bufferContinuation = continuation
            bufferTask = Task { [weak self] in
                for await readOnlyBuffer in bufferStream {
                    guard let self, !Task.isCancelled else { break }
                    let pcmBuffer = AVAudioPCMBuffer(copying: readOnlyBuffer)
                    self.request?.append(pcmBuffer)
                    onLevel(Self.rmsLevel(from: pcmBuffer))
                }
            }

            self.audioEngine = engine
            do {
                try Self.installAudioTap(
                    on: inputNode,
                    format: format,
                    bufferContinuation: continuation
                )
                engine.prepare()
                try engine.start()
            } catch {
                stop()
                return .unavailable("Could not start microphone engine.")
            }

            task = recognizer.recognitionTask(with: req) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let errText = error?.localizedDescription
                Task { @MainActor [weak self] in
                    if let text {
                        self?.latestTranscript = text
                        onTranscript(text)
                    }
                    if let errText, self?.task != nil {
                        onError(errText)
                    }
                }
            }
            return .started
        #endif
    }

    @discardableResult
    func stop() -> String {
        let final = latestTranscript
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
        return final
    }

    private nonisolated static func installAudioTap(
        on inputNode: AVAudioInputNode,
        format: AVAudioFormat,
        bufferContinuation: AsyncStream<AVReadOnlyAudioPCMBuffer>.Continuation
    ) throws {
        try inputNode.installAudioTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            bufferContinuation.yield(buffer)
        }
    }

    private nonisolated static func rmsLevel(from buffer: AVAudioPCMBuffer) -> CGFloat {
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

enum VoiceAudioRecorderError: Error, LocalizedError, Sendable {
    case noRecording

    var errorDescription: String? {
        switch self {
        case .noRecording:
            "No audio recording available."
        }
    }
}

/// Records compact `.m4a` audio clips for Mac Whisper transcription (`POST /voice/transcribe`).
@MainActor
final class VoiceAudioRecorder {
    private var recorder: AVAudioRecorder?
    private var meterTask: Task<Void, Never>?
    private var outputURL: URL?

    func start(onLevel: @escaping @MainActor (CGFloat) -> Void) async -> VoiceDictationStartResult {
        #if targetEnvironment(simulator)
            return .unavailable("Microphone recording is unavailable in the Simulator.")
        #else
            let allowed = await AVAudioApplication.requestRecordPermission()
            guard allowed else {
                return .unavailable("Allow Microphone access in Settings.")
            }
            stopAndDiscard()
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
                rec.record()
                self.recorder = rec
                self.outputURL = url
                meterTask = Task { [weak self] in
                    while !Task.isCancelled, let active = self?.recorder, active.isRecording {
                        active.updateMeters()
                        let decibels = active.averagePower(forChannel: 0)
                        let normalized = CGFloat(min(1, max(0, (decibels + 50) / 50)))
                        onLevel(normalized)
                        try? await Task.sleep(nanoseconds: 80_000_000)
                    }
                }
                return .started
            } catch {
                return .unavailable("Could not start audio recorder.")
            }
        #endif
    }

    func stopAndReadData() throws -> Data {
        meterTask?.cancel()
        meterTask = nil
        recorder?.stop()
        recorder = nil
        guard let url = outputURL else { throw VoiceAudioRecorderError.noRecording }
        defer {
            try? FileManager.default.removeItem(at: url)
            outputURL = nil
        }
        return try Data(contentsOf: url)
    }

    func stopAndDiscard() {
        meterTask?.cancel()
        meterTask = nil
        recorder?.stop()
        recorder = nil
        if let url = outputURL {
            try? FileManager.default.removeItem(at: url)
            outputURL = nil
        }
    }
}
