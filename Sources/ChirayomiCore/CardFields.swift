import Foundation

/// Fills in a Yomitan card format. Yomitan renders the markers about the word; the ones about where it was read are
/// filled in here, since Yomitan never sees the screen.
public enum CardFields {
    /// Markers Yomitan can't know. Those without a value here (e.g. `screenshot`) are left empty.
    static let contextMarkers: Set<String> = [
        "sentence", "cloze-prefix", "cloze-body", "cloze-suffix", "document-title", "url", "screenshot",
        "clipboard-image", "clipboard-text", "popup-selection-text", "selection-text",
    ]

    public static func markers(in template: String) -> [String] {
        template.matches(of: #/\{([^{}]+)\}/#).map { String($0.1) }
    }

    /// The markers to ask Yomitan for.
    public static func yomitanMarkers(in templates: some Sequence<String>) -> [String] {
        Array(Set(templates.flatMap(markers)).subtracting(contextMarkers)).sorted()
    }

    public static func contextValues(cloze: Cloze, documentTitle: String) -> [String: String] {
        ["sentence": escape(cloze.sentence), "cloze-prefix": escape(cloze.prefix), "cloze-body": escape(cloze.body),
         "cloze-suffix": escape(cloze.suffix), "document-title": escape(documentTitle)]
    }

    public static func render(_ template: String, values: [String: String]) -> String {
        template.replacing(#/\{([^{}]+)\}/#) { values[String($0.1)] ?? "" }
    }

    public static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}
