import CoreGraphics
import Foundation

/// Decides when to look a word up, and when a lookup or the popup is no longer wanted.
///
/// The two are separate: a popup closes when the pointer leaves it, while a lookup is dropped when the pointer leaves
/// the word. Each lookup has an ID, so what a dropped one still finds can be told apart and ignored.
public struct ScanState: Sendable {
    public struct Input: Sendable {
        public var point: CGPoint
        public var time: TimeInterval
        /// The scan key is down, and no other modifier key.
        public var isKeyHeld: Bool
        public var isOtherModifierHeld = false
        /// A key was just typed, or the mouse button is down.
        public var isBusy = false
        public var isInPopup = false
        public var isNearPopup = false

        public init(point: CGPoint, time: TimeInterval, isKeyHeld: Bool) {
            self.point = point
            self.time = time
            self.isKeyHeld = isKeyHeld
        }
    }

    public struct Decision: Equatable, Sendable {
        /// The ID of a lookup to start at the pointer.
        public var start: Int?
        public var cancelsLookup = false
        public var closesPopup = false
    }

    private struct Lookup { var id: Int; var point: CGPoint; var time: TimeInterval }

    static let holdTime = 0.12
    static let wordDistance: CGFloat = 24
    /// How long a lookup may take before another word can replace it with the key still held. If every movement did,
    /// none would finish while the pointer moves.
    static let patience = 1.0

    private var heldSince: TimeInterval?
    /// The key was pressed as part of something else, such as typing a capital: ignored until it's let go.
    private var isSpoiled = false
    private var lastPoint: CGPoint?
    private var lookup: Lookup?
    private var lastID = 0

    public init() {}

    public mutating func update(_ input: Input) -> Decision {
        var decision = Decision()
        let hasLeftWord = lookup.map { hypot(input.point.x - $0.point.x, input.point.y - $0.point.y) > Self.wordDistance } ?? false
        guard input.isKeyHeld else {
            heldSince = nil
            isSpoiled = input.isOtherModifierHeld
            lastPoint = nil
            if hasLeftWord {
                lookup = nil
                decision.cancelsLookup = true
            }
            decision.closesPopup = !input.isNearPopup
            return decision
        }
        if heldSince == nil { heldSince = input.time }
        if input.isBusy, !input.isInPopup, !isSpoiled {
            isSpoiled = true
            // The key is often held long enough before the other one, as in Shift+Enter, for a lookup to have started.
            decision.cancelsLookup = lookup != nil
            decision.closesPopup = true
            lookup = nil
        }
        guard !isSpoiled, input.time - heldSince! > Self.holdTime, !input.isInPopup else { return decision }
        if let lookup {
            guard hasLeftWord, input.time - lookup.time > Self.patience else { return decision }
            decision.cancelsLookup = true
        }
        if let lastPoint, hypot(input.point.x - lastPoint.x, input.point.y - lastPoint.y) < 3 { return decision }
        lastPoint = input.point
        lastID += 1
        lookup = Lookup(id: lastID, point: input.point, time: input.time)
        decision.start = lastID
        return decision
    }

    public func isCurrent(_ id: Int) -> Bool { lookup?.id == id }

    public mutating func finish(_ id: Int) {
        if isCurrent(id) { lookup = nil }
    }

    public mutating func cancel() { lookup = nil }
}
