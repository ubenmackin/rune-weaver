// Rune Weaver Core Tests — LaunchAgentPlistBuilder and AlwaysOnMode types.

import Foundation
@testable import RuneWeaverCore
import Testing

struct AlwaysOnTypesTests {
    @Test func `app plist sets crash restart keep alive and throttle`() throws {
        let logs = URL(fileURLWithPath: "/tmp/rw-logs", isDirectory: true)
        let data = try LaunchAgentPlistBuilder.buildAppAgentPlist(
            executablePath: "/Applications/Rune Weaver.app/Contents/MacOS/RuneWeaverApp",
            logsDirectory: logs
        )
        let plist = try #require(
            try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        )
        #expect(plist["Label"] as? String == LaunchAgentPlistBuilder.appLabel)
        #expect(plist["RunAtLoad"] as? Bool == true)
        #expect(plist["ThrottleInterval"] as? Int == 10)
        #expect(plist["ProcessType"] as? String == "Interactive")
        let keepAlive = try #require(plist["KeepAlive"] as? [String: Bool])
        #expect(keepAlive["SuccessfulExit"] == false)
        #expect(plist["ProgramArguments"] as? [String] == ["/Applications/Rune Weaver.app/Contents/MacOS/RuneWeaverApp"])
    }

    @Test func `headless plist targets serve subcommand`() throws {
        let logs = URL(fileURLWithPath: "/tmp/rw-logs", isDirectory: true)
        let data = try LaunchAgentPlistBuilder.buildHeadlessAgentPlist(
            cliPath: "/usr/local/bin/rune-weaver",
            extraArguments: ["--port", "8080"],
            logsDirectory: logs
        )
        let plist = try #require(
            try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        )
        #expect(plist["Label"] as? String == LaunchAgentPlistBuilder.headlessLabel)
        #expect(plist["ProcessType"] as? String == "Background")
        #expect(plist["ProgramArguments"] as? [String] == ["/usr/local/bin/rune-weaver", "serve", "--port", "8080"])
    }
}
