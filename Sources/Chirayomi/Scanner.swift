import AppKit
import ChirayomiCore

extension ScanKey {
    var flag: CGEventFlags {
        switch self {
        case .shift: .maskShift
        case .control: .maskControl
        case .option: .maskAlternate
        case .command: .maskCommand
        }
    }
}

/// Watches the scan key, and looks up the word under the pointer while it's held by itself.
@MainActor
final class Scanner {
    var config: Config { didSet { reload() } }
    var isEnabled = true { didSet { if !isEnabled { stop() } } }
    private(set) var service: LookupService?
    /// Whether text recognition is loaded; see Recognizer.warmUp.
    private var isReady = false
    private let capture = Capture()
    private let popup = Popup()
    private var timer: Timer?
    private var state = ScanState()
    private var task: Task<Void, Never>?
    /// What the popup shows, with the ID of its lookup.
    private var shown: (id: Int, result: LookupResult, window: WindowUnderPointer?)?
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
        var input = ScanState.Input(point: point, time: ProcessInfo.processInfo.systemUptime, isKeyHeld: modifiers == config.scanKey.flag)
        input.isOtherModifierHeld = !input.isKeyHeld && !modifiers.isEmpty
        input.isBusy = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < 0.5
            || CGEventSource.buttonState(.combinedSessionState, button: .left)
        input.isInPopup = popup.contains(point)
        input.isNearPopup = popup.isVisible && popup.keeps(point)
        let decision = state.update(input)
        if decision.cancelsLookup { task?.cancel() }
        if decision.closesPopup { closePopup() }
        if let id = decision.start { task = Task { [weak self] in await self?.scan(point, id: id) } }
    }

    private func stop() {
        task?.cancel()
        state.cancel()
        closePopup()
    }

    private func closePopup() {
        popup.hide()
        shown = nil
    }

    private func scan(_ point: CGPoint, id: Int) async {
        defer { state.finish(id) }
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
            guard state.isCurrent(id), let (selection, lines) = found else { return }
            func onScreen(_ length: Int) -> CGRect {
                (selection.boxes(matching: length, in: lines).first ?? .zero).offsetBy(dx: shot.rect.minX, dy: shot.rect.minY)
            }
            place = onScreen(1)
            guard let result = try await service.look(up: selection), state.isCurrent(id) else { return }
            states = [:]
            shown = (id, result, window)
            popup.show(PopupHTML.page(result, states: states), at: onScreen(result.matchedLength))
        } catch {
            guard state.isCurrent(id) else { return }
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
            if self.shown?.id == shown.id { set(state) }
        }
    }
}
