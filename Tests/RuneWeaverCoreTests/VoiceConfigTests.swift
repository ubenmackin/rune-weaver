// Rune Weaver Core Tests — Voice config validation and TOML round-trip tests.

import Foundation
@testable import RuneWeaverCore
import Testing

@Suite("Voice Config")
struct VoiceConfigTests {
    @Test
    func `TOML serialization and parsing round-trips all voice keys`() throws {
        var config = RuneWeaverConfig()
        config.llm.providers["mlx"] = ProviderConfig(model: "test-model")
        config.voice = VoiceConfig(
            sttProvider: "auto",
            whisperModel: "small.en",
            ttsProvider: "kokoro",
            ttsVoice: "af_heart",
            ttsSpeed: 1.25,
            language: "en-US",
            autoBootstrap: false,
            idleUnloadSeconds: 180
        )
        try config.validate()

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-voice-cfg-\(UUID().uuidString).toml")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        try config.save(to: tempURL)
        let loaded = try RuneWeaverConfig.load(from: tempURL)
        #expect(loaded.voice == config.voice)
    }

    @Test
    func `Rejects out-of-range speed language and idle unload`() {
        var badSpeed = RuneWeaverConfig()
        badSpeed.voice.ttsSpeed = 2.5
        #expect(throws: ConfigError.self) { try badSpeed.validate() }

        var badLang = RuneWeaverConfig()
        badLang.voice.language = "english with spaces!"
        #expect(throws: ConfigError.self) { try badLang.validate() }

        var badIdle = RuneWeaverConfig()
        badIdle.voice.idleUnloadSeconds = 9999
        #expect(throws: ConfigError.self) { try badIdle.validate() }

        var badProvider = RuneWeaverConfig()
        badProvider.voice.sttProvider = "cloud-magic"
        #expect(throws: ConfigError.self) { try badProvider.validate() }
    }
}
