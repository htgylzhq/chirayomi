import CoreGraphics
import Foundation
import Testing
@testable import ChirayomiCore

/// Stands in for Yomitan and Anki, and records what they're asked.
final class FakeServices: URLProtocol {
    struct Call { var name: String; var body: [String: Any] }
    nonisolated(unsafe) static var calls: [Call] = []
    nonisolated(unsafe) static var acceptsProfileIndex = true
    nonisolated(unsafe) static var isDuplicate = false
    /// The request for the audio alone fails.
    nonisolated(unsafe) static var audioFails = false

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host()?.hasSuffix(".invalid") == true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var data = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65536)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(contentsOf: buffer[..<count]) }
        }
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let isAnki = request.url!.host()!.hasPrefix("anki")
        let name = isAnki ? body["action"] as! String : request.url!.lastPathComponent
        Self.calls.append(Call(name: name, body: body))
        let (status, answer) = isAnki ? (200, Self.anki(name)) : Self.yomitan(name, body)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: answer, options: .fragmentsAllowed))
        client?.urlProtocolDidFinishLoading(self)
    }

    static func anki(_ action: String) -> Any {
        switch action {
        case "canAddNotesWithErrorDetail": return ["result": [isDuplicate ? ["canAdd": false, "error": "duplicate"] : ["canAdd": true]], "error": NSNull()] as [String: Any]
        case "addNote": return ["result": 42, "error": NSNull()] as [String: Any]
        default: return ["result": NSNull(), "error": NSNull()] as [String: Any]
        }
    }

    /// Profile 0, the active one, is Japanese; 1 is English.
    static func yomitan(_ path: String, _ body: [String: Any]) -> (Int, Any) {
        var profile = 0
        if let index = body["profileIndex"] as? Int, acceptsProfileIndex || path == "ankiCardFormats" {
            guard index < 2 else { return (400, ["error": "no such profile"]) }
            profile = index
        }
        switch path {
        case "yomitanVersion": return (200, ["version": "1"])
        case "termEntries":
            let text = body["term"] as! String
            let word = (profile == 0 ? ["学校", "曖昧"] : ["school", "reluctant"]).first { text.hasPrefix($0) }
            let entries = word.map { [["headwords": [["term": $0, "sources": [["originalText": $0]]]]]] } ?? []
            return (200, ["dictionaryEntries": entries])
        case "ankiCardFormats":
            return (200, [["name": "Word", "type": "term", "deck": "D\(profile)", "model": "M",
                           "fields": ["Word": ["value": "{expression}"], "Audio": ["value": "{audio}"], "Gone": ["value": "{single-glossary-gone}"],
                                      "Sentence": ["value": "{cloze-prefix}<b>{cloze-body}</b>{cloze-suffix}"]]]])
        case "ankiFields":
            let markers = body["markers"] as! [String]
            if audioFails, markers == ["audio"] { return (503, "temporarily unavailable") }
            if markers.contains("single-glossary-gone") { return (500, "The partial single-glossary-gone could not be found") }
            let values = markers.reduce(into: [String: String]()) { $0[$1] = $1 == "audio" ? "[sound:a.mp3]" : "<\($1)>" }
            let media = markers.contains("audio") ? ["a.mp3", "unused.mp3"].map { ["ankiFilename": $0, "content": "AA=="] } : []
            return (200, ["fields": [values], "audioMedia": media, "dictionaryMedia": []] as [String: Any])
        default: return (404, [:] as [String: Any])
        }
    }
}

@Suite(.serialized) struct ServiceTests {
    let service = LookupService(yomitan: YomitanClient(base: URL(string: "http://yomitan.invalid")!),
                                anki: AnkiClient(url: URL(string: "http://anki.invalid")!, key: nil))

    init() {
        URLProtocol.registerClass(FakeServices.self)
        FakeServices.calls = []
        FakeServices.acceptsProfileIndex = true
        FakeServices.isDuplicate = false
        FakeServices.audioFails = false
    }

    func selection(_ text: String, at index: Int) throws -> Selection {
        let boxes = (0..<text.count).map { CGRect(x: $0 * 10, y: 0, width: 10, height: 20) }
        let line = TextLine(characters: Array(text), boxes: boxes, box: CGRect(x: 0, y: 0, width: text.count * 10, height: 20))
        return try #require(Selection(at: CGPoint(x: index * 10 + 5, y: 10), in: [line]))
    }

    @Test func eachLanguageUsesItsProfile() async throws {
        let japanese = try #require(try await service.look(up: selection("彼は曖昧だ。", at: 2)))
        let english = try #require(try await service.look(up: selection("I am reluctant.", at: 8)))
        #expect(japanese.formats.map(\.deck) == ["D0"])
        #expect(english.formats.map(\.deck) == ["D1"])
        #expect(english.entries[0].cloze == Cloze(prefix: "I am ", body: "reluctant", suffix: "."))
    }

    @Test func olderYomitanUsesTheActiveProfileOnly() async throws {
        FakeServices.acceptsProfileIndex = false
        #expect(try await service.look(up: selection("彼は曖昧だ。", at: 2)) != nil)
        await #expect(throws: ServiceError.self) { try await service.look(up: selection("I am reluctant.", at: 8)) }
    }

    @Test func unknownWordsGiveNothing() async throws {
        #expect(try await service.look(up: selection("彼は変だ。", at: 2)) == nil)
    }

    @Test func cardIsAddedWithItsMedia() async throws {
        let result = try #require(try await service.look(up: selection("I am reluctant.", at: 8)))
        #expect(try await service.addCard(result, entry: 0, format: result.formats[0], documentTitle: "T", tags: ["x"]) == 42)
        let params = try #require(FakeServices.calls.last { $0.name == "addNote" }?.body["params"] as? [String: Any])
        let note = try #require(params["note"] as? [String: Any])
        #expect(note["deckName"] as? String == "D1")
        // The marker of a removed dictionary leaves its field empty and the others filled.
        #expect(note["fields"] as? [String: String] == ["Word": "<expression>", "Audio": "[sound:a.mp3]", "Gone": "", "Sentence": "I am <b>reluctant</b>."])
        let stored = FakeServices.calls.filter { $0.name == "storeMediaFile" }.compactMap { ($0.body["params"] as? [String: Any])?["filename"] as? String }
        #expect(stored == ["a.mp3"])
    }

    @Test func failureWithARemovedDictionaryAddsNoIncompleteCard() async throws {
        let result = try #require(try await service.look(up: selection("I am reluctant.", at: 8)))
        FakeServices.audioFails = true
        await #expect(throws: ServiceError.self) { try await service.addCard(result, entry: 0, format: result.formats[0], documentTitle: "", tags: []) }
        #expect(!FakeServices.calls.contains { ["storeMediaFile", "addNote"].contains($0.name) })
    }

    @Test func duplicateStoresNothing() async throws {
        let result = try #require(try await service.look(up: selection("I am reluctant.", at: 8)))
        FakeServices.isDuplicate = true
        await #expect(throws: ServiceError("duplicate")) { try await service.addCard(result, entry: 0, format: result.formats[0], documentTitle: "", tags: []) }
        #expect(!FakeServices.calls.contains { ["storeMediaFile", "addNote"].contains($0.name) })
    }
}
