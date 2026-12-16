import Foundation
import Testing
@testable import ChirayomiCore

struct ConfigTests {
    let file = ConfigFile(url: .temporaryDirectory.appending(path: "chirayomi-\(UUID().uuidString)/config.json"))

    func write(_ text: String) throws {
        try FileManager.default.createDirectory(at: file.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file.url)
    }

    func text() throws -> String { String(decoding: try Data(contentsOf: file.url), as: UTF8.self) }

    @Test func lookingAtTheFileLeavesItAsItIs() throws {
        for content in [#"{"ankiConnectKey": "k"}"#, "{ not JSON"] {
            try write(content)
            try file.createIfMissing()
            #expect(try text() == content)
        }
    }

    @Test func missingFileIsCreatedWithTheDefaults() throws {
        try file.createIfMissing()
        #expect(try file.load() == Config())
        #expect(FileManager.default.fileExists(atPath: file.url.path))
    }

    @Test func changingASettingKeepsEditsMadeByHand() throws {
        _ = try file.update { $0.scanKey = .option }
        try write(#"{"scanKey": "option", "ankiConnectKey": "k", "profiles": {"ja": 2}}"#)
        let config = try file.update { $0.ignoredApps = ["a.b"] }
        #expect(config.scanKey == .option && config.ankiConnectKey == "k" && config.profiles == ["ja": 2] && config.ignoredApps == ["a.b"])
        #expect(try file.load() == config)
    }

    @Test func unreadableFileIsNotReplaced() throws {
        try write("{ not JSON")
        #expect(throws: (any Error).self) { try file.update { $0.scanKey = .option } }
        #expect(try text() == "{ not JSON")
    }
}
