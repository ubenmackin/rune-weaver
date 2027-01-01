// Rune Weaver iOS — Sequential Mac Kokoro audio chunk player + on-device AVSpeechSynthesizer.

import AVFoundation
import Foundation
import Observation
import OSLog

private let playbackLogger = Logger(subsystem: "com.volcrypt.RuneWeaver", category: "VoicePlayback")

/// Plays streamed WAV/audio chunks from the Mac or falls back to on-device Apple speech synthesis.
@Observable
@MainActor
final class VoicePlaybackService: NSObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    private(set) var isPlaying = false

    private var queue: [Data] = []
    private var activePlayer: AVAudioPlayer?
    private let synthesizer = AVSpeechSynthesizer()
    private var onIdle: (@MainActor () -> Void)?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func setIdleHandler(_ handler: @escaping @MainActor () -> Void) {
        onIdle = handler
    }

    func enqueueAudioChunk(base64: String) {
        guard !base64.isEmpty, let data = Data(base64Encoded: base64) else { return }
        queue.append(data)
        playNextIfNeeded()
    }

    func speakOnDevice(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        stop()
        configurePlaybackSession()
        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        isPlaying = true
        synthesizer.speak(utterance)
    }

    func stop() {
        queue.removeAll()
        activePlayer?.stop()
        activePlayer = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isPlaying = false
    }

    private func playNextIfNeeded() {
        guard activePlayer == nil, !queue.isEmpty else { return }
        let next = queue.removeFirst()
        configurePlaybackSession()
        do {
            let player = try AVAudioPlayer(data: next)
            player.delegate = self
            player.prepareToPlay()
            activePlayer = player
            isPlaying = true
            player.play()
        } catch {
            activePlayer = nil
            playNextIfNeeded()
            if activePlayer == nil, queue.isEmpty {
                isPlaying = false
                onIdle?()
            }
        }
    }

    private func configurePlaybackSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
        } catch {
            playbackLogger.error("Failed to configure audio playback session: \(error.localizedDescription, privacy: .public)")
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_: AVAudioPlayer, successfully _: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.activePlayer = nil
            if self.queue.isEmpty {
                self.isPlaying = false
                self.onIdle?()
            } else {
                self.playNextIfNeeded()
            }
        }
    }

    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didFinish _: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isPlaying = false
            self.onIdle?()
        }
    }
}
