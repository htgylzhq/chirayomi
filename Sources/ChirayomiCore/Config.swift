import Foundation

public enum ScanKey: String, Codable, CaseIterable, Sendable {
    case shift, control, option, command
}

/// The settings. Keys missing from the file get their defaults.
public struct Config: Codable, Equatable, Sendable {
    public var scanKey = ScanKey.shift
    public var yomitanURL = "http://127.0.0.1:19633"
    public var ankiConnectURL = "http://127.0.0.1:8765"
    public var ankiConnectKey: String?
    public var tags = ["chirayomi"]
    /// Yomitan profiles by language ("ja", "en"), where the automatic choice is wrong. The first profile is 0.
    public var profiles: [String: Int] = [:]
    /// Bundle identifiers of apps not to scan, such as the browser that has Yomitan.
    public var ignoredApps: [String] = []

    public init() {}

    public init(from decoder: Decoder) throws {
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

    public func service() throws -> LookupService {
        guard let yomitan = URL(string: yomitanURL), let anki = URL(string: ankiConnectURL) else { throw ServiceError("config.json has an invalid URL") }
        let overrides = profiles.reduce(into: [Language: Int]()) { if let language = Language(rawValue: $1.key) { $0[language] = $1.value } }
        return LookupService(yomitan: YomitanClient(base: yomitan), anki: AnkiClient(url: anki, key: ankiConnectKey), profileOverrides: overrides)
    }
}

/// config.json, which is also edited by hand: it's never written from settings read earlier, nor when it can't be read.
public struct ConfigFile: Sendable {
    public let url: URL

    public init(url: URL = .applicationSupportDirectory.appending(path: "Chirayomi/config.json")) { self.url = url }

    private var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    public func load() throws -> Config {
        exists ? try JSONDecoder().decode(Config.self, from: Data(contentsOf: url)) : Config()
    }

    /// Changes the settings in the file, and returns all of them as they are now.
    public func update(_ edit: (inout Config) -> Void) throws -> Config {
        var config = try load()
        edit(&config)
        try save(config)
        return config
    }

    public func createIfMissing() throws {
        if !exists { try save(Config()) }
    }

    private func save(_ config: Config) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(config).write(to: url, options: .atomic)
    }
}
