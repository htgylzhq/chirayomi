import ChirayomiCore
import CoreGraphics
import Foundation

enum ScanKey: String, Codable, CaseIterable {
    case shift, control, option, command

    var flag: CGEventFlags {
        switch self {
        case .shift: .maskShift
        case .control: .maskControl
        case .option: .maskAlternate
        case .command: .maskCommand
        }
    }
}

/// ~/Library/Application Support/Chirayomi/config.json. Missing keys get their defaults.
struct Config: Codable {
    var scanKey = ScanKey.shift
    var yomitanURL = "http://127.0.0.1:19633"
    var ankiConnectURL = "http://127.0.0.1:8765"
    var ankiConnectKey: String?
    var tags = ["chirayomi"]
    /// Yomitan profiles by language ("ja", "en"), where the automatic choice is wrong. The first profile is 0.
    var profiles: [String: Int] = [:]
    /// Bundle identifiers of apps not to scan, such as the browser that has Yomitan.
    var ignoredApps: [String] = []

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) throws -> T { try values.decodeIfPresent(T.self, forKey: key) ?? fallback }
        scanKey = try value(.scanKey, scanKey)
        yomitanURL = try value(.yomitanURL, yomitanURL)
        ankiConnectURL = try value(.ankiConnectURL, ankiConnectURL)
        ankiConnectKey = try values.decodeIfPresent(String.self, forKey: .ankiConnectKey)
        tags = try value(.tags, tags)
        profiles = try value(.profiles, profiles)
        ignoredApps = try value(.ignoredApps, ignoredApps)
    }

    static let url = URL.applicationSupportDirectory.appending(path: "Chirayomi/config.json")

    static func load() throws -> Config {
        guard FileManager.default.fileExists(atPath: url.path) else { return Config() }
        return try JSONDecoder().decode(Config.self, from: Data(contentsOf: url))
    }

    func save() throws {
        try FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: Self.url, options: .atomic)
    }

    func service() throws -> LookupService {
        guard let yomitan = URL(string: yomitanURL), let anki = URL(string: ankiConnectURL) else { throw ServiceError("config.json has an invalid URL") }
        let overrides = profiles.reduce(into: [Language: Int]()) { if let language = Language(rawValue: $1.key) { $0[language] = $1.value } }
        return LookupService(yomitan: YomitanClient(base: yomitan), anki: AnkiClient(url: anki, key: ankiConnectKey), profileOverrides: overrides)
    }
}
