import AppKit
import ChirayomiCore
import WebKit

enum CardState: Equatable {
    case ready, adding, added, failed(String)
}

enum PopupHTML {
    static func page(_ result: LookupResult, states: [String: CardState]) -> String {
        let entries = result.entries.enumerated().map { index, entry -> String in
            func value(_ marker: String) -> String { entry.values[marker] ?? "" }
            let word = value("furigana").isEmpty ? value("expression") : value("furigana")
            let buttons = result.formats.indices.map { button(entry: index, format: $0, formats: result.formats, states: states) }.joined()
            let details = ["phonetic-transcriptions", "pitch-accent-graphs", "frequencies"].map(value).filter { !$0.isEmpty }
                .map { "<div class=\"detail\">\($0)</div>" }.joined()
            return "<section><header><span class=\"word\">\(word)</span>\(buttons)</header>\(details)\(value("glossary"))</section>"
        }.joined()
        return document(entries)
    }

    static func message(_ text: String) -> String { document("<p class=\"message\">\(CardFields.escape(text))</p>") }

    static func key(entry: Int, format: Int) -> String { "\(entry)/\(format)" }

    private static func button(entry: Int, format: Int, formats: [CardFormat], states: [String: CardState]) -> String {
        let name = formats.count > 1 ? " " + CardFields.escape(formats[format].name) : ""
        switch states[key(entry: entry, format: format)] ?? .ready {
        case .ready: return "<a class=\"add\" href=\"chirayomi://add/\(entry)/\(format)\">＋\(name)</a>"
        case .adding: return "<span class=\"add\">…\(name)</span>"
        case .added: return "<span class=\"add done\">✓\(name)</span>"
        case .failed(let message): return "<a class=\"add failed\" href=\"chirayomi://add/\(entry)/\(format)\">!\(name)</a><span class=\"error\">\(CardFields.escape(message))</span>"
        }
    }

    /// Dictionaries bring their own HTML, so the page can't run scripts (see Popup) or load anything.
    private static func document(_ body: String) -> String {
        """
        <!DOCTYPE html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:">
        <style>
        :root { color-scheme: light dark; --line: color-mix(in srgb, CanvasText 15%, transparent); }
        body { font: 14px/1.5 -apple-system, "Hiragino Sans", sans-serif; margin: 0; padding: 10px 14px; background: Canvas; color: CanvasText; overflow-wrap: anywhere; }
        section + section { border-top: 1px solid var(--line); margin-top: 10px; padding-top: 10px; }
        header { display: flex; align-items: baseline; gap: 10px; flex-wrap: wrap; }
        .word { font-size: 24px; line-height: 1.6; }
        .add { margin-left: auto; text-decoration: none; padding: 1px 10px; border: 1px solid var(--line); border-radius: 6px; color: LinkText; }
        .done { color: green; } .failed { color: #c33; }
        .error { flex-basis: 100%; color: #c33; font-size: 12px; }
        .detail { font-size: 12px; opacity: .85; } .detail ul, .detail ol { margin: 0; padding-left: 18px; }
        .detail svg { height: 46px; width: auto; }
        .message { margin: 4px 0; opacity: .8; }
        </style></head><body>\(body)</body></html>
        """
    }
}

@MainActor
final class Popup: NSObject, WKNavigationDelegate {
    var onAdd: ((_ entry: Int, _ format: Int) -> Void)?
    private let panel: NSPanel
    private let web: WKWebView
    private let highlight: NSWindow
    /// Where the pointer may be without the popup closing, in AppKit's coordinates.
    private var keepArea = CGRect.null
    private(set) var isVisible = false
    static let size = CGSize(width: 440, height: 330)

    override init() {
        panel = NSPanel(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: CGRect(origin: .zero, size: Self.size), configuration: configuration)
        highlight = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        super.init()
        web.navigationDelegate = self
        web.wantsLayer = true
        web.layer?.cornerRadius = 10
        web.layer?.masksToBounds = true
        panel.contentView = web
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        for window in [panel, highlight] {
            window.level = .popUpMenu
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
        }
        highlight.isOpaque = false
        highlight.ignoresMouseEvents = true
        highlight.backgroundColor = NSColor.systemYellow.withAlphaComponent(0.3)
        highlight.hasShadow = false
    }

    /// - Parameter word: The word's place on screen, in global points from the top left.
    func show(_ html: String, at word: CGRect) {
        let word = Self.flipped(word)
        let screen = (NSScreen.screens.first { $0.frame.intersects(word) } ?? NSScreen.main)?.visibleFrame ?? .zero
        var origin = CGPoint(x: word.minX, y: word.minY - 6 - Self.size.height)
        if origin.y < screen.minY { origin.y = word.maxY + 6 }
        origin.y = min(max(origin.y, screen.minY), screen.maxY - Self.size.height)
        origin.x = min(max(origin.x, screen.minX), screen.maxX - Self.size.width)
        panel.setFrameOrigin(origin)
        highlight.setFrame(word.insetBy(dx: -1, dy: -1), display: true)
        keepArea = panel.frame.union(word).insetBy(dx: -24, dy: -24)
        update(html)
        highlight.orderFrontRegardless()
        panel.orderFrontRegardless()
        isVisible = true
    }

    func update(_ html: String) { web.loadHTMLString(html, baseURL: nil) }

    func hide() {
        guard isVisible else { return }
        panel.orderOut(nil)
        highlight.orderOut(nil)
        isVisible = false
    }

    func contains(_ point: CGPoint) -> Bool { isVisible && panel.frame.contains(Self.flipped(CGRect(origin: point, size: .zero)).origin) }

    func keeps(_ point: CGPoint) -> Bool { keepArea.contains(Self.flipped(CGRect(origin: point, size: .zero)).origin) }

    /// Between coordinates from the top left of the main display and AppKit's from its bottom left.
    private static func flipped(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: (NSScreen.screens.first?.frame.height ?? 0) - rect.maxY, width: rect.width, height: rect.height)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        // The popup's own page. Anything else a dictionary's HTML leads to is turned down.
        if action.navigationType == .other, url.absoluteString == "about:blank" { return .allow }
        let parts = url.pathComponents.compactMap(Int.init)
        if url.scheme == "chirayomi", url.host() == "add", parts.count == 2 { onAdd?(parts[0], parts[1]) }
        return .cancel
    }
}
