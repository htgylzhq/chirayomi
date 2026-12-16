import CoreGraphics
import Testing
@testable import ChirayomiCore

/// A line of characters 10 points wide and 20 high.
private func line(_ text: String, x: CGFloat = 0, y: CGFloat) -> TextLine {
    let boxes = text.indices.enumerated().map { CGRect(x: x + CGFloat($0.offset) * 10, y: y, width: 10, height: 20) }
    return TextLine(characters: Array(text), boxes: boxes, box: CGRect(x: x, y: y, width: CGFloat(text.count) * 10, height: 20))
}

@Test func japaneseStartsAtThePointer() throws {
    let selection = try #require(Selection(at: CGPoint(x: 55, y: 10), in: [line("雨だ。彼は曖昧に笑った。終わり", y: 0)]))
    #expect(selection.language == .japanese)
    #expect(selection.lookupText == "曖昧に笑った。")
    #expect(selection.cloze(matching: 2) == Cloze(prefix: "彼は", body: "曖昧", suffix: "に笑った。"))
}

@Test func englishStartsAtTheWord() throws {
    let selection = try #require(Selection(at: CGPoint(x: 125, y: 10), in: [line("She was reluctant to go. Then left.", y: 0)]))
    #expect(selection.language == .english)
    #expect(selection.cloze(matching: 9) == Cloze(prefix: "She was ", body: "reluctant", suffix: " to go."))
}

@Test func wrappedLinesAreJoined() throws {
    let lines = [line("He was quite re-", y: 0), line("luctant to leave", y: 24), line("the house.", y: 48)]
    let selection = try #require(Selection(at: CGPoint(x: 135, y: 10), in: lines))
    #expect(selection.cloze(matching: 9).sentence == "He was quite reluctant to leave the house.")
    #expect(selection.boxes(matching: 9, in: lines).count == 2)
}

@Test func separateItemsAreNotJoined() throws {
    let lines = [line("設定", y: 0), line("アプリケーションを終了する", y: 24)]
    let selection = try #require(Selection(at: CGPoint(x: 5, y: 34), in: lines))
    #expect(selection.cloze(matching: 1).sentence == "アプリケーションを終了する")
}

private func sentence(of lines: [TextLine], line index: Int) throws -> String {
    try #require(Selection(at: CGPoint(x: lines[index].box.minX + 105, y: lines[index].box.midY), in: lines)).cloze(matching: 1).sentence
}

@Test func listItemsThatGetShorterAreNotJoined() throws {
    let lines = ["牛乳とパンと卵を駅前の店で買ってから家に帰る予定", "図書館で借りた本を返してから散歩する", "部屋の掃除と洗濯をする"]
        .enumerated().map { line($0.element, y: CGFloat($0.offset) * 24) }
    #expect(try sentence(of: lines, line: 1) == "図書館で借りた本を返してから散歩する")
    #expect(try sentence(of: lines, line: 2) == "部屋の掃除と洗濯をする")
}

@Test func listItemsOfTheSameLengthAreNotJoined() throws {
    for items in [["TASK-101 画面の表示を直す", "TASK-102 検索の速度を測る", "TASK-103 設定の説明を書く"],
                  ["・画面の表示を直してから確認する", "・検索の速度を測ってから報告する", "・設定の説明を書いてから公開する"],
                  ["1) 画面の表示を直してから確認", "2) 検索の速度を測ってから報告", "3) 設定の説明を書いてから公開"]] {
        let lines = items.enumerated().map { line($0.element, y: CGFloat($0.offset) * 24) }
        for index in items.indices { #expect(try sentence(of: lines, line: index) == items[index]) }
    }
}

@Test func shortParagraphsAreKeptApart() throws {
    let lines = ["彼女は長い間ずっと迷っていたが最後", "には駅へ向かった。", "外は雨だった。"].enumerated().map { line($0.element, y: CGFloat($0.offset) * 24) }
    #expect(try sentence(of: lines, line: 0) == "彼女は長い間ずっと迷っていたが最後には駅へ向かった。")
}

@Test func wrappedJapaneseIsJoinedFromAnyLine() throws {
    let lines = ["彼女は長い間ずっと迷っていたが最後", "には自分の気持ちを正直に伝えること", "に決めてそのまま駅へ向かった。"]
        .enumerated().map { line($0.element, y: CGFloat($0.offset) * 24) }
    for index in lines.indices {
        #expect(try sentence(of: lines, line: index) == "彼女は長い間ずっと迷っていたが最後には自分の気持ちを正直に伝えることに決めてそのまま駅へ向かった。")
    }
}

@Test func nothingAwayFromText() {
    #expect(Selection(at: CGPoint(x: 5, y: 200), in: [line("曖昧", y: 0)]) == nil)
    #expect(Selection(at: CGPoint(x: 5, y: 10), in: [line("123", y: 0)]) == nil)
}

@Test func abbreviationsDoNotEndASentence() {
    let text = Array("Mr. Smith paid 3.5 dollars. He left.")
    #expect(String(text[Sentence.range(around: 5, in: text)]) == "Mr. Smith paid 3.5 dollars.")
}

@Test func sharedBoxesAreDivided() {
    let shared = CGRect(x: 0, y: 0, width: 40, height: 20)
    let line = TextLine(text: "曖昧", rawBoxes: [shared, shared], box: shared)
    #expect(line.boxes.map(\.minX) == [0, 20])
}

@Test func cardFields() {
    let cloze = Cloze(prefix: "a < b ", body: "word", suffix: ".")
    let values = CardFields.contextValues(cloze: cloze, documentTitle: "T").merging(["audio": "[sound:x.mp3]"]) { $1 }
    #expect(CardFields.render("{cloze-prefix}<b>{cloze-body}</b>{audio}{screenshot}", values: values) == "a &lt; b <b>word</b>[sound:x.mp3]")
    #expect(CardFields.yomitanMarkers(in: ["{audio}{sentence}", "{glossary}"]) == ["audio", "glossary"])
}
