// Rune Weaver iOS — Device-local Voice Mode preferences (STT & TTS routing).

import Foundation
import Observation

/// Speech-to-text source for Voice Mode on this iOS/iPadOS device.
enum VoiceSTTPreference: String, CaseIterable, Identifiable, Sendable {
    case onDevice = "on_device"
    case macWhisper = "mac_whisper"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .onDevice: "On-Device"
        case .macWhisper: "Mac Whisper"
        }
    }

    var detail: String {
        switch self {
        case .onDevice: "Instant live captions using Apple on-device speech recognition."
        case .macWhisper: "Uploads audio over VPN to your Mac's Whisper engine."
        }
    }
}

/// Text-to-speech source for spoken replies on this iOS/iPadOS device.
enum VoiceTTSPreference: String, CaseIterable, Identifiable, Sendable {
    case macKokoro = "mac_kokoro"
    case onDevice = "on_device"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .macKokoro: "Mac Kokoro"
        case .onDevice: "On-Device"
        }
    }

    var detail: String {
        switch self {
        case .macKokoro: "Streams neural Kokoro audio chunks from your Mac."
        case .onDevice: "Speaks replies immediately with Apple's on-device voice."
        }
    }
}

/// Persists device-only Voice Mode preferences without modifying server config.
@Observable
@MainActor
final class VoicePreferencesStore {
    static let sttKey = "runeweaver.ios.voice.sttPreference"
    static let ttsKey = "runeweaver.ios.voice.ttsPreference"

    private let defaults: UserDefaults

    var sttPreference: VoiceSTTPreference {
        didSet { defaults.set(sttPreference.rawValue, forKey: Self.sttKey) }
    }

    var ttsPreference: VoiceTTSPreference {
        didSet { defaults.set(ttsPreference.rawValue, forKey: Self.ttsKey) }
    }

    init(defaults: UserDefaults = UserDefaults(suiteName: KeychainTokenStore.appGroup) ?? .standard) {
        self.defaults = defaults
        let rawSTT = defaults.string(forKey: Self.sttKey) ?? ""
        self.sttPreference = VoiceSTTPreference(rawValue: rawSTT) ?? .onDevice
        let rawTTS = defaults.string(forKey: Self.ttsKey) ?? ""
        self.ttsPreference = VoiceTTSPreference(rawValue: rawTTS) ?? .macKokoro
    }
}
