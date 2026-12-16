import CoreGraphics
import Foundation

public enum Language: String, CaseIterable, Sendable {
    case japanese = "ja"
    case english = "en"

    /// The language of the character under the pointer, or nil for digits, punctuation and spaces.
    public init?(_ character: Character) {
        guard let scalar = character.unicodeScalars.first else { return nil }
        switch scalar.value {
        case 0x3041...0x309F, 0x30A1...0x30FF, 0x3005, 0x3007, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF66...0xFF9F:
            self = .japanese
        case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F:
            self = .english
        default:
            return nil
        }
    }
}

/// A recognized line. Boxes are in points from the top left of the captured area.
public struct TextLine: Sendable {
    public var characters: [Character]
    public var boxes: [CGRect]
    public var box: CGRect

    public init(characters: [Character], boxes: [CGRect], box: CGRect) {
        precondition(characters.count == boxes.count)
        self.characters = characters
        self.boxes = boxes
        self.box = box
    }

    /// Text recognition often gives neighbouring characters one shared box. This divides such a box between them,
    /// counting half-width characters as about half as wide.
    public init(text: String, rawBoxes: [CGRect], box: CGRect) {
        let characters = Array(text)
        var boxes = rawBoxes
        var start = 0
        while start < boxes.count {
            var end = start + 1
            while end < boxes.count, boxes[end].isClose(to: boxes[start]) { end += 1 }
            if end - start > 1 {
                let shared = boxes[start]
                let weights = characters[start..<end].map { $0.isASCII ? 0.55 : 1.0 }
                let total = weights.reduce(0, +)
                var x = shared.minX
                for (offset, weight) in weights.enumerated() {
                    let width = shared.width * weight / total
                    boxes[start + offset] = CGRect(x: x, y: shared.minY, width: width, height: shared.height)
                    x += width
                }
            }
            start = end
        }
        self.init(characters: characters, boxes: boxes, box: box)
    }
}

extension TextLine {
    public func offsetBy(dx: CGFloat, dy: CGFloat) -> TextLine {
        TextLine(characters: characters, boxes: boxes.map { $0.offsetBy(dx: dx, dy: dy) }, box: box.offsetBy(dx: dx, dy: dy))
    }
}

extension CGRect {
    func isClose(to other: CGRect) -> Bool {
        abs(minX - other.minX) < 0.5 && abs(maxX - other.maxX) < 0.5
    }
}

public struct TextPosition: Equatable, Sendable {
    public var line: Int
    public var character: Int
}

public enum TextLocator {
    /// The character at `point`, or nil when the pointer isn't on text.
    public static func position(at point: CGPoint, in lines: [TextLine]) -> TextPosition? {
        let candidates = lines.indices.filter { index in
            let box = lines[index].box
            return !lines[index].characters.isEmpty && box.insetBy(dx: -4, dy: -box.height * 0.2).contains(point)
        }
        guard let line = candidates.min(by: { abs(lines[$0].box.midY - point.y) < abs(lines[$1].box.midY - point.y) }) else { return nil }
        func distance(_ box: CGRect) -> CGFloat { max(box.minX - point.x, point.x - box.maxX, 0) }
        let boxes = lines[line].boxes
        guard let character = boxes.indices.min(by: { distance(boxes[$0]) < distance(boxes[$1]) }),
              distance(boxes[character]) <= 6 else { return nil }
        return TextPosition(line: line, character: character)
    }
}

/// Lines that belong together, joined to one text.
public struct Paragraph: Sendable {
    public var characters: [Character] = []
    /// Where each character came from; nil for a space added between lines.
    public var sources: [TextPosition?] = []

    /// The paragraph around a line. Only the lines are known, so it's told from their shape: a line that text wraps
    /// after reaches the right edge of its column, while the items of a list end anywhere.
    public init(around index: Int, in lines: [TextLine]) {
        let order = lines.indices.sorted { lines[$0].box.midY < lines[$1].box.midY }
        guard let start = order.firstIndex(of: index) else { return }
        var column = [index]
        for other in order[..<start].reversed() where Self.isBelow(lines[column[0]], lines[other]) { column.insert(other, at: 0) }
        for other in order[(start + 1)...] where Self.isBelow(lines[other], lines[column.last!]) { column.append(other) }

        let edge = column.map { lines[$0].box.maxX }.max()!
        let isFull = zip(column, column.dropFirst()).map { Self.isFull(lines[$0], before: lines[$1], edge: edge) }
        // Lines that stop short without ending a sentence are items, and then the longest one only looks full.
        let short = zip(column, isFull).filter { !$1 && !Self.endsSentence(lines[$0]) }.count
        let isList = short > 0 && short >= isFull.filter { $0 }.count
        func wraps(_ upper: Int) -> Bool {
            !isList && isFull[upper] && !Self.startsItem(lines[column[upper + 1]], after: lines[column[upper]])
        }
        var first = column.firstIndex(of: index)!, last = first
        while first > 0, wraps(first - 1) { first -= 1 }
        while last + 1 < column.count, wraps(last) { last += 1 }
        for member in column[first...last] { append(lines[member], index: member) }
    }

    /// Whether a line is right below another, in the same column and of about the same size.
    private static func isBelow(_ lower: TextLine, _ upper: TextLine) -> Bool {
        let a = upper.box, b = lower.box, height = max(a.height, b.height), gap = b.minY - a.maxY
        return height > 0 && b.midY > a.midY && gap < height * 0.9 && gap > -height * 0.4
            && min(a.height, b.height) / height > 0.7 && abs(a.minX - b.minX) < height * 2.5
    }

    /// Whether the first word of the next line wouldn't have fit on this one. Japanese wraps between any characters.
    private static func isFull(_ line: TextLine, before next: TextLine, edge: CGFloat) -> Bool {
        let isEnglish = next.characters.first.flatMap(Language.init) == .english
        let word = isEnglish ? next.characters.prefix { !$0.isWhitespace }.count : 1
        let width = next.boxes.prefix(word).reduce(CGRect.null) { $0.union($1) }.width
        return line.box.maxX + width + line.box.height * 1.2 >= edge
    }

    private static func endsSentence(_ line: TextLine) -> Bool {
        line.characters.last.map { "。．.！？!?」』”\"".contains($0) } ?? false
    }

    /// Whether a line starts with a bullet or a number, or just as the line before it, as with issue numbers.
    private static func startsItem(_ line: TextLine, after previous: TextLine) -> Bool {
        let text = String(line.characters)
        if text.prefixMatch(of: #/\s*([•・●○◦■□▪▶※①-⑳]|[-–*]\s|\(?\d{1,3}[.)、．）]\D)/#) != nil { return true }
        return zip(line.characters, previous.characters).prefix { $0 == $1 }.count >= 5
    }

    private mutating func append(_ line: TextLine, index: Int) {
        if let last = characters.last, let first = line.characters.first, Language(first) == .english {
            if last == "-", first.isLowercase {
                characters.removeLast()
                sources.removeLast()
            } else if last != " ", last.isASCII {
                characters.append(" ")
                sources.append(nil)
            }
        }
        for (offset, character) in line.characters.enumerated() {
            characters.append(character)
            sources.append(TextPosition(line: index, character: offset))
        }
    }
}

public enum Sentence {
    private static let abbreviations: Set<String> = ["mr", "mrs", "ms", "dr", "prof", "st", "vs", "etc", "e.g", "i.e", "no", "fig"]

    /// The range of the sentence around `index`, without spaces at its ends.
    public static func range(around index: Int, in text: [Character]) -> Range<Int> {
        guard text.indices.contains(index) else { return 0..<0 }
        var start = 0
        var position = 0
        var end = text.count
        while position < text.count {
            if isEnd(position, in: text) {
                var next = position + 1
                while next < text.count, "。！？!?.」』）)”’\"".contains(text[next]) { next += 1 }
                if next > index { end = next; break }
                start = next
                position = next
            } else {
                position += 1
            }
        }
        while start < end, text[start].isWhitespace { start += 1 }
        while end > start, text[end - 1].isWhitespace { end -= 1 }
        return start..<end
    }

    private static func isEnd(_ index: Int, in text: [Character]) -> Bool {
        switch text[index] {
        case "。", "！", "？", "!", "?": return true
        case ".":
            guard index + 1 == text.count || text[index + 1].isWhitespace || "”\")".contains(text[index + 1]) else { return false }
            var wordStart = index
            while wordStart > 0, text[wordStart - 1].isLetter || text[wordStart - 1] == "." { wordStart -= 1 }
            let word = String(text[wordStart..<index]).lowercased()
            return !abbreviations.contains(word) && !(word.count == 1 && word != "i")
        default: return false
        }
    }
}

/// What's looked up: the text from the word under the pointer on, and the sentence it's in.
public struct Selection: Sendable {
    public var language: Language
    public var paragraph: Paragraph
    public var sentence: Range<Int>
    public var start: Int

    static let scanLength: [Language: Int] = [.japanese: 20, .english: 60]

    public init?(at point: CGPoint, in lines: [TextLine]) {
        guard let position = TextLocator.position(at: point, in: lines) else { return nil }
        let paragraph = Paragraph(around: position.line, in: lines)
        guard var start = paragraph.sources.firstIndex(of: position), let language = Language(paragraph.characters[start]) else { return nil }
        if language == .english {
            func isWord(_ index: Int) -> Bool {
                let character = paragraph.characters[index]
                return Language(character) == .english || "'’-".contains(character)
            }
            while start > 0, isWord(start - 1) { start -= 1 }
            while Language(paragraph.characters[start]) != .english { start += 1 }
        }
        self.language = language
        self.paragraph = paragraph
        self.start = start
        sentence = Sentence.range(around: start, in: paragraph.characters)
    }

    public var lookupText: String {
        let end = min(sentence.upperBound, start + Self.scanLength[language]!)
        return String(paragraph.characters[start..<max(start, end)])
    }

    public func cloze(matching length: Int) -> Cloze {
        let end = min(start + length, sentence.upperBound)
        return Cloze(prefix: String(paragraph.characters[sentence.lowerBound..<start]),
                     body: String(paragraph.characters[start..<end]),
                     suffix: String(paragraph.characters[end..<sentence.upperBound]))
    }

    /// The area of an English paragraph without any Japanese in it, or nil for other text.
    public func englishArea(in lines: [TextLine]) -> CGRect? {
        guard language == .english, !paragraph.characters.contains(where: { Language($0) == .japanese }) else { return nil }
        return Set(paragraph.sources.compactMap { $0?.line }).reduce(CGRect.null) { $0.union(lines[$1].box) }
    }

    /// The boxes of the first `length` characters, one for each line they're on.
    public func boxes(matching length: Int, in lines: [TextLine]) -> [CGRect] {
        var result: [Int: CGRect] = [:]
        for source in paragraph.sources[start..<min(start + length, paragraph.sources.count)] {
            guard let source else { continue }
            let box = lines[source.line].boxes[source.character]
            result[source.line] = result[source.line].map { $0.union(box) } ?? box
        }
        return result.sorted { $0.key < $1.key }.map(\.value)
    }
}

public struct Cloze: Equatable, Sendable {
    public var prefix: String
    public var body: String
    public var suffix: String

    public init(prefix: String, body: String, suffix: String) {
        self.prefix = prefix
        self.body = body
        self.suffix = suffix
    }

    public var sentence: String { prefix + body + suffix }
}
