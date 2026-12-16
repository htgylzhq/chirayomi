import CoreGraphics
import Foundation

/// A word found at the pointer, with what's needed to show it and to make cards.
public struct LookupResult: Sendable {
    public struct Entry: Sendable {
        public var values: [String: String]
        public var cloze: Cloze
    }

    public var selection: Selection
    public var profile: Int?
    public var entries: [Entry]
    public var formats: [CardFormat]
    public var matchedLength: Int
}

public struct LookupService: Sendable {
    public let yomitan: YomitanClient
    public let anki: AnkiClient
    public var profileOverrides: [Language: Int]
    static let shown = ["furigana", "expression", "glossary", "pitch-accent-graphs", "phonetic-transcriptions", "frequencies"]
    static let limit = 4

    public init(yomitan: YomitanClient, anki: AnkiClient, profileOverrides: [Language: Int] = [:]) {
        self.yomitan = yomitan
        self.anki = anki
        self.profileOverrides = profileOverrides
    }

    /// Nil when no dictionary has the word.
    public func look(up selection: Selection) async throws -> LookupResult? {
        let profiles = try await yomitan.profiles(overrides: profileOverrides)
        guard let index = profiles.index[selection.language] else {
            throw ServiceError(profiles.selectable
                ? "No Yomitan profile has a dictionary for this language (\(selection.language.rawValue))."
                : "Yomitan’s active profile isn’t for this language (\(selection.language.rawValue)). Switch it, or use Yomitan 26.12.8.0 or later to have it chosen for you.")
        }
        let profile = profiles.selectable ? index : nil
        let text = selection.lookupText
        async let match = yomitan.terms(text, profile: profile)
        async let rendered = yomitan.fields(text, markers: Self.shown, limit: Self.limit, media: false, profile: profile)
        async let formats = yomitan.cardFormats(profile: profile)
        let (lengths, values) = try await (match.lengths, rendered.entries)
        guard let longest = lengths.max(), longest > 0, !values.isEmpty else { return nil }
        let entries = zip(values, lengths).map { LookupResult.Entry(values: $0, cloze: selection.cloze(matching: $1)) }
        return LookupResult(selection: selection, profile: profile, entries: entries, formats: try await formats, matchedLength: longest)
    }

    /// The finished fields of a card, and the media they use.
    public func card(_ result: LookupResult, entry: Int, format: CardFormat, documentTitle: String) async throws -> (fields: [String: String], media: [Media]) {
        let markers = CardFields.yomitanMarkers(in: format.fields.values)
        let answer = try await yomitan.fields(result.selection.lookupText, markers: markers, limit: entry + 1, media: true, profile: result.profile)
        guard answer.entries.indices.contains(entry) else { throw ServiceError("Yomitan no longer finds this entry") }
        let values = answer.entries[entry].merging(CardFields.contextValues(cloze: result.entries[entry].cloze, documentTitle: documentTitle)) { $1 }
        return (format.fields.mapValues { CardFields.render($0, values: values) }, answer.media)
    }

    public func addCard(_ result: LookupResult, entry: Int, format: CardFormat, documentTitle: String, tags: [String]) async throws -> Int {
        let card = try await card(result, entry: entry, format: format, documentTitle: documentTitle)
        return try await anki.add(format: format, fields: card.fields, media: card.media, tags: tags)
    }
}
