import AppKit
import ChirayomiCore

/// `Chirayomi --probe <image> <x> <y> [<page>]`: looks up the word at a place in a picture and prints what a card would get.
/// It needs no permission and adds nothing to Anki. x and y are in pixels from the top left;
/// the popup's HTML is written to `page`.
enum Probe {
    static func run(_ arguments: [String]) async -> Int32 {
        guard arguments.count == 3 || arguments.count == 4, let x = Double(arguments[1]), let y = Double(arguments[2]),
              let image = NSImage(contentsOfFile: arguments[0])?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            print("usage: Chirayomi --probe <image> <x> <y> [<page>]")
            return 2
        }
        do {
            let clock = ContinuousClock()
            let warm = clock.now
            try Recognizer.warmUp()
            print("warmed up in \(clock.now - warm)")
            let began = clock.now
            let found = try Recognizer.selection(at: CGPoint(x: x, y: y), in: image, size: CGSize(width: image.width, height: image.height))
            print("recognized in \(clock.now - began)")
            guard let (selection, lines) = found else { print("no text there"); return 1 }
            for line in lines { print("  \(String(line.characters))") }
            print("language: \(selection.language.rawValue)\nlooked up: \(selection.lookupText)")
            let service = try ConfigFile().load().service()
            let profiles = try await service.yomitan.profiles(overrides: service.profileOverrides)
            print("profiles: \(profiles.index.map { "\($0.key.rawValue)=\($0.value)" }.sorted()) selectable: \(profiles.selectable)")
            let lookup = clock.now
            guard let result = try await service.look(up: selection) else { print("not in the dictionaries"); return 1 }
            print("found in \(clock.now - lookup), \(result.entries.count) entries")
            if arguments.count == 4 { try PopupHTML.page(result, states: [:]).write(toFile: arguments[3], atomically: true, encoding: .utf8) }
            for entry in result.entries { print("  \(entry.values["expression"] ?? "?")  \(entry.cloze.prefix)【\(entry.cloze.body)】\(entry.cloze.suffix)") }
            for format in result.formats {
                let card = try await service.card(result, entry: 0, format: format, documentTitle: "probe")
                print("card: \(format.deck) / \(format.model), \(card.media.count) media")
                for (name, value) in card.fields.sorted(by: { $0.key < $1.key }) { print("  \(name) [\(value.count)] \(value.prefix(60).replacingOccurrences(of: "\n", with: " "))") }
            }
            return 0
        } catch {
            print("error: \(error.localizedDescription)")
            return 1
        }
    }
}
