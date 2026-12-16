import AppKit
import ChirayomiCore

/// Watches the scan key, and looks up the word under the pointer while it's held by itself.
@MainActor
final class Scanner {
    var config: Config { didSet { reload() } }
    var isEnabled = true { didSet { if !isEnabled { cancel() } } }
    private(set) var service: LookupService?
    /// Whether text recognition is loaded; see Recognizer.warmUp.
    private var isReady = false
    private let capture = Capture()
    private let popup = Popup()
    private var timer: Timer?
    private var heldSince: Date?
    /// The key was pressed as part of something else, such as typing a capital: ignored until it's let go.
    private var isSpoiled = false
    private var lastPoint: CGPoint?
    private var task: Task<Void, Never>?
    private var shown: (result: LookupResult, window: WindowUnderPointer?)?
    private var states: [String: CardState] = [:]

    init(config: Config) {
        self.config = config
        popup.onAdd = { [weak self] in self?.add(entry: $0, format: $1) }
        reload()
        Task { [weak self] in
            await Task.detached(priority: .userInitiated) { try? Recognizer.warmUp() }.value
            self?.isReady = true
        }
        // Reading the modifier keys' state needs no permission and tells nothing about what's typed.
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        timer.tolerance = 0.01
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func reload() { service = try? config.service() }

    private func tick() {
        guard isEnabled else { return }
        let point = CGEvent(source: nil)?.location ?? .zero
        let modifiers = CGEventSource.flagsState(.combinedSessionState).intersection([.maskShift, .maskControl, .maskAlternate, .maskCommand])
        guard modifiers == config.scanKey.flag else {
            heldSince = nil
            isSpoiled = !modifiers.isEmpty
            lastPoint = nil
            if popup.isVisible, !popup.keeps(point) { cancel() }
            return
        }
        let now = Date()
        if heldSince == nil { heldSince = now }
        let sinceKey = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        if sinceKey < 0.5 || CGEventSource.buttonState(.combinedSessionState, button: .left) {
            if !popup.contains(point) { isSpoiled = true }
        }
        guard !isSpoiled, now.timeIntervalSince(heldSince!) > 0.12, task == nil, !popup.contains(point) else { return }
        if let lastPoint, hypot(point.x - lastPoint.x, point.y - lastPoint.y) < 3 { return }
        lastPoint = point
        task = Task { [weak self] in
            await self?.scan(point)
            self?.task = nil
        }
    }

    private func cancel() {
        task?.cancel()
        popup.hide()
        shown = nil
    }

    private func scan(_ point: CGPoint) async {
        let window = WindowUnderPointer(at: point)
        if let id = window?.bundleID, config.ignoredApps.contains(id) { return }
        guard let service else { return }
        var place = CGRect(x: point.x - 8, y: point.y - 8, width: 16, height: 16)
        guard isReady else {
            popup.show(PopupHTML.message("Getting text recognition ready. This takes up to a minute after installing or updating."), at: place)
            return
        }
        do {
            let shot = try await capture.shot(around: point)
            let local = CGPoint(x: point.x - shot.rect.minX, y: point.y - shot.rect.minY)
            let found = try await Task.detached(priority: .userInitiated) {
                try Recognizer.selection(at: local, in: shot.image, size: shot.rect.size)
            }.value
            guard !Task.isCancelled, let (selection, lines) = found else { return }
            func onScreen(_ length: Int) -> CGRect {
                (selection.boxes(matching: length, in: lines).first ?? .zero).offsetBy(dx: shot.rect.minX, dy: shot.rect.minY)
            }
            place = onScreen(1)
            guard let result = try await service.look(up: selection), !Task.isCancelled else { return }
            states = [:]
            shown = (result, window)
            popup.show(PopupHTML.page(result, states: states), at: onScreen(result.matchedLength))
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            shown = nil
            let offline = error is URLError ? "Yomitan isn’t answering. Is the browser open, with “Enable Yomitan API” on?" : error.localizedDescription
            popup.show(PopupHTML.message(offline), at: place)
        }
    }

    private func add(entry: Int, format: Int) {
        guard let service, let shown, shown.result.formats.indices.contains(format), shown.result.entries.indices.contains(entry) else { return }
        let key = PopupHTML.key(entry: entry, format: format)
        guard states[key] != .adding, states[key] != .added else { return }
        func set(_ state: CardState) {
            states[key] = state
            popup.update(PopupHTML.page(shown.result, states: states))
        }
        set(.adding)
        let tags = config.tags
        Task {
            let state: CardState
            do {
                _ = try await service.addCard(shown.result, entry: entry, format: shown.result.formats[format],
                                              documentTitle: shown.window?.documentTitle ?? "", tags: tags)
                state = .added
            } catch {
                state = .failed(error is URLError ? "Anki or Yomitan isn’t answering. Are both open?" : error.localizedDescription)
            }
            // Another word may have been looked up meanwhile.
            if self.shown?.result.selection.paragraph.characters == shown.result.selection.paragraph.characters,
               self.shown?.result.selection.start == shown.result.selection.start { set(state) }
        }
    }
}
