import Foundation

public struct ServiceError: LocalizedError, Equatable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

private func post(_ url: URL, _ body: [String: Any], timeout: TimeInterval) async throws -> (Any, Int) {
    var request = URLRequest(url: url, timeoutInterval: timeout)
    request.httpMethod = "POST"
    request.httpBody = try JSONSerialization.data(withJSONObject: body)
    let (data, response) = try await URLSession.shared.data(for: request)
    return (try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed), (response as? HTTPURLResponse)?.statusCode ?? 0)
}

public struct CardFormat: Sendable {
    public var name: String
    public var deck: String
    public var model: String
    public var fields: [String: String]
}

public struct Media: Sendable {
    public var filename: String
    public var base64: String
}

public struct TermMatch: Sendable {
    /// How many characters of the text each entry matched, in Yomitan's order.
    public var lengths: [Int]
    public var headwords: [[String]]
}

/// The Yomitan API (github.com/yomidevs/yomitan-api).
public actor YomitanClient {
    public struct Profiles: Sendable {
        public var index: [Language: Int] = [:]
        /// Whether lookups can name a profile. Older versions of Yomitan always use the active one.
        public var selectable = false
    }

    private let base: URL
    private var known: (profiles: Profiles, at: Date)?

    public init(base: URL) { self.base = base }

    private func call(_ path: String, _ body: [String: Any] = [:], timeout: TimeInterval = 10) async throws -> Any {
        let (value, status) = try await post(base.appendingPathComponent(path), body, timeout: timeout)
        guard status == 200 else { throw ServiceError("Yomitan API: \(path) failed (\(status)): \(value)") }
        return value
    }

    /// Whether Yomitan takes a request. Not getting an answer at all is an error.
    private func accepts(_ path: String, _ body: [String: Any]) async throws -> Bool {
        do {
            _ = try await call(path, body)
            return true
        } catch is ServiceError {
            return false
        }
    }

    public func version() async throws -> String {
        guard let version = (try await call("yomitanVersion", timeout: 3) as? [String: Any])?["version"] as? String else {
            throw ServiceError("Yomitan API: unexpected answer")
        }
        return version
    }

    /// Finds which profile is for which language by looking up a word of each, so nothing has to be set up.
    public func profiles(overrides: [Language: Int] = [:]) async throws -> Profiles {
        if let known, Date().timeIntervalSince(known.at) < 60 { return known.profiles }
        _ = try await version()
        var profiles = Profiles()
        // A version that takes the index turns an impossible one down; an older one ignores it.
        profiles.selectable = try await !accepts("termEntries", ["term": "a", "profileIndex": 9999])
        var count = 0
        if profiles.selectable {
            while count < 20, try await accepts("ankiCardFormats", ["profileIndex": count]) { count += 1 }
        }
        for (language, word) in [(Language.japanese, "学校"), (.english, "school")] {
            for index in 0..<max(count, 1) {
                let match = try await terms(word, profile: profiles.selectable ? index : nil)
                if match.headwords.contains(where: { $0.contains(word) }) {
                    profiles.index[language] = index
                    break
                }
            }
        }
        if profiles.selectable { profiles.index.merge(overrides) { $1 } }
        known = (profiles, Date())
        return profiles
    }

    private func body(_ body: [String: Any], _ profile: Int?) -> [String: Any] {
        guard let profile else { return body }
        return body.merging(["profileIndex": profile]) { $1 }
    }

    public func terms(_ text: String, profile: Int?) async throws -> TermMatch {
        let answer = try await call("termEntries", body(["term": text], profile)) as? [String: Any]
        let entries = answer?["dictionaryEntries"] as? [[String: Any]] ?? []
        let headwords = entries.map { $0["headwords"] as? [[String: Any]] ?? [] }
        return TermMatch(
            lengths: headwords.map { words in
                words.flatMap { $0["sources"] as? [[String: Any]] ?? [] }.compactMap { ($0["originalText"] as? String)?.count }.max() ?? 0
            },
            headwords: headwords.map { $0.compactMap { $0["term"] as? String } }
        )
    }

    public func cardFormats(profile: Int?) async throws -> [CardFormat] {
        let formats = try await call("ankiCardFormats", body([:], profile)) as? [[String: Any]] ?? []
        return formats.compactMap { format in
            guard format["type"] as? String == "term", let deck = format["deck"] as? String, !deck.isEmpty,
                  let model = format["model"] as? String, !model.isEmpty else { return nil }
            let fields = (format["fields"] as? [String: [String: Any]] ?? [:]).compactMapValues { $0["value"] as? String }
            return CardFormat(name: format["name"] as? String ?? "", deck: deck, model: model, fields: fields)
        }
    }

    /// Yomitan's values for `markers`, for each of the first `limit` entries.
    public func fields(_ text: String, markers: [String], limit: Int, media: Bool, profile: Int?) async throws -> (entries: [[String: String]], media: [Media]) {
        let request: [String: Any] = ["text": text, "type": "term", "markers": markers, "maxEntries": limit, "includeMedia": media]
        do {
            return Self.parse(try await call("ankiFields", body(request, profile), timeout: 30))
        } catch let error as ServiceError where markers.count > 1 && Self.isMissingMarker(error) {
            // One marker of a dictionary that was renamed or removed fails the whole request: leave only that one empty.
            var entries: [[String: String]] = []
            var files: [Media] = []
            for marker in markers {
                let part: (entries: [[String: String]], media: [Media])
                do {
                    part = try await fields(text, markers: [marker], limit: limit, media: media, profile: profile)
                } catch let error as ServiceError where Self.isMissingMarker(error) {
                    continue
                }
                while entries.count < part.entries.count { entries.append([:]) }
                for (index, entry) in part.entries.enumerated() { entries[index].merge(entry) { $1 } }
                files += part.media
            }
            return (entries, files)
        }
    }

    /// Whether Yomitan turned a marker down because it doesn't know it, rather than failed.
    private static func isMissingMarker(_ error: ServiceError) -> Bool {
        error.message.contains("The partial") && error.message.contains("could not be found")
    }

    static func parse(_ answer: Any) -> (entries: [[String: String]], media: [Media]) {
        let answer = answer as? [String: Any] ?? [:]
        let entries = (answer["fields"] as? [[String: Any]] ?? []).map { $0.compactMapValues { $0 as? String } }
        let media = ["audioMedia", "dictionaryMedia"].flatMap { answer[$0] as? [[String: Any]] ?? [] }.compactMap { file -> Media? in
            guard let filename = file["ankiFilename"] as? String, let content = file["content"] as? String else { return nil }
            return Media(filename: filename, base64: content)
        }
        return (entries, media)
    }
}

/// AnkiConnect (github.com/FooSoft/anki-connect), version 6 of its API.
public struct AnkiClient: Sendable {
    let url: URL
    let key: String?

    public init(url: URL, key: String?) {
        self.url = url
        self.key = key
    }

    @discardableResult
    private func call(_ action: String, _ params: [String: Any] = [:], timeout: TimeInterval = 10) async throws -> Any? {
        var body: [String: Any] = ["action": action, "version": 6, "params": params]
        if let key { body["key"] = key }
        let (value, _) = try await post(url, body, timeout: timeout)
        let answer = value as? [String: Any]
        if let error = answer?["error"] as? String { throw ServiceError(error) }
        return answer?["result"]
    }

    public func version() async throws -> Int { try await call("version", timeout: 3) as? Int ?? 0 }

    public func add(format: CardFormat, fields: [String: String], media: [Media], tags: [String]) async throws -> Int {
        let note: [String: Any] = [
            "deckName": format.deck, "modelName": format.model, "fields": fields, "tags": tags,
            "options": ["allowDuplicate": false, "duplicateScope": "collection"],
        ]
        // Checked first, so a duplicate doesn't leave its media behind.
        if let check = (try await call("canAddNotesWithErrorDetail", ["notes": [note]]) as? [[String: Any]])?.first,
           check["canAdd"] as? Bool == false {
            throw ServiceError(check["error"] as? String ?? "Anki can’t add this note")
        }
        for file in media where fields.values.contains(where: { $0.contains(file.filename) }) {
            try await call("storeMediaFile", ["filename": file.filename, "data": file.base64], timeout: 30)
        }
        guard let id = try await call("addNote", ["note": note]) as? Int else { throw ServiceError("Anki didn’t add the note") }
        return id
    }
}
