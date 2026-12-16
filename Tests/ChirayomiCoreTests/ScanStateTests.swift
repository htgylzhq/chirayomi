import CoreGraphics
import Testing
@testable import ChirayomiCore

struct ScanStateTests {
    let word = CGPoint(x: 100, y: 100), otherWord = CGPoint(x: 400, y: 100)

    func input(_ point: CGPoint, _ time: Double, held: Bool, nearPopup: Bool = false) -> ScanState.Input {
        var input = ScanState.Input(point: point, time: time, isKeyHeld: held)
        input.isNearPopup = nearPopup
        return input
    }

    /// Holds the key at a point until a lookup starts, and gives its ID.
    func start(_ state: inout ScanState, at point: CGPoint, time: Double) throws -> Int {
        #expect(state.update(input(point, time, held: true)).start == nil)
        return try #require(state.update(input(point, time + 0.2, held: true)).start)
    }

    @Test func lookupGoesOnAfterTheKeyIsLetGoAtTheWord() throws {
        var state = ScanState()
        let id = try start(&state, at: word, time: 0)
        #expect(!state.update(input(CGPoint(x: 105, y: 102), 0.3, held: false)).cancelsLookup)
        #expect(state.isCurrent(id))
    }

    @Test func leavingTheWordDropsTheLookupAndAnotherCanStart() throws {
        var state = ScanState()
        let old = try start(&state, at: word, time: 0)
        #expect(state.update(input(otherWord, 0.3, held: false)).cancelsLookup)
        #expect(!state.isCurrent(old))
        let new = try start(&state, at: otherWord, time: 0.4)
        // The dropped lookup ends only now, and must not end the new one.
        state.finish(old)
        #expect(state.isCurrent(new))
    }

    @Test func closingThePopupOfAnotherWordKeepsTheLookup() throws {
        var state = ScanState()
        let id = try start(&state, at: otherWord, time: 0)
        let decision = state.update(input(otherWord, 0.3, held: false, nearPopup: false))
        #expect(decision.closesPopup && !decision.cancelsLookup)
        #expect(state.isCurrent(id))
    }

    @Test func movingWithTheKeyHeldWaitsUnlessTheLookupIsStuck() throws {
        var state = ScanState()
        let id = try start(&state, at: word, time: 0)
        #expect(state.update(input(otherWord, 0.5, held: true)) == ScanState.Decision())
        #expect(state.isCurrent(id))
        let decision = state.update(input(otherWord, 2, held: true))
        #expect(decision.cancelsLookup && decision.start != nil && decision.start != id)
    }

    @Test func sameWordLookedUpAgainHasAnotherID() throws {
        var state = ScanState()
        let first = try start(&state, at: word, time: 0)
        state.finish(first)
        _ = state.update(input(word, 1, held: false))
        #expect(try start(&state, at: word, time: 2) != first)
    }

    @Test func typingWithTheKeyStartsNothing() {
        var state = ScanState(), typing = input(word, 0, held: true)
        typing.isBusy = true
        #expect(state.update(typing).start == nil)
        #expect(state.update(input(word, 1, held: true)).start == nil)
    }

    /// Shift+Enter for a new line, with Shift held long enough before Enter for a lookup to start.
    @Test func typingAfterALookupStartedDropsItAndClosesThePopup() throws {
        var state = ScanState()
        let id = try start(&state, at: word, time: 0)
        var typing = input(word, 0.3, held: true, nearPopup: true)
        typing.isBusy = true
        let decision = state.update(typing)
        #expect(decision.cancelsLookup && decision.closesPopup && decision.start == nil)
        #expect(!state.isCurrent(id))
        #expect(state.update(input(otherWord, 2, held: true)).start == nil)
        _ = state.update(input(word, 3, held: false))
        _ = try start(&state, at: word, time: 4)
    }
}
