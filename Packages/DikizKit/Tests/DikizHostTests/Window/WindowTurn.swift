import Testing

/// One window test at a time, across every suite of the target.
///
/// A window's words come from the task that draws it (`L10n.scoped` is task-local), and SwiftUI brings every open window
/// up to date inside whichever task turns the main run loop (`WindowTest.settle`, `RunLoop.main.run`): a test that turns
/// it would draw the windows of the tests beside it in its own language. So every test that opens a window or turns the
/// run loop takes the turn first (`SpeaksTrait` does, for each test and argument), and the next one waits for it, at its
/// first `await`, before it has made anything. A test that waits (`await`) with a window open lets the run loop turn
/// with no task at all: then the window is drawn with `L10n.bundle`, English in `swift test`, so such a test speaks
/// English (every one does).
enum WindowTurn {
    /// The current task holds the turn (its child tasks too).
    @TaskLocal static var isHeld = false

    /// Runs `body` holding the turn: when no other test holds it, in the order they asked. At once when this task holds
    /// it already (a test's own language inside its suite's).
    static func take(_ body: @Sendable () async throws -> Void) async throws {
        if isHeld { return try await body() }
        await line.enter()
        do {
            try await $isHeld.withValue(true) { try await body() }
        } catch {
            await line.leave()
            throw error
        }
        await line.leave()
    }

    /// A Swift Testing test that opens a window or turns the run loop without the turn: an issue, so a suite added
    /// later cannot leak its language into the others' windows. (XCTest runs in a process of its own, one test at a
    /// time.)
    static func check(_ what: String, sourceLocation: SourceLocation = #_sourceLocation) {
        guard Test.current != nil, !isHeld else { return }
        Issue.record("\(what) without the window turn: give the suite (or the test) a language, .english, .turkish or .pseudo, which takes it",
                     sourceLocation: sourceLocation)
    }

    private static let line = Line()

    /// First come, first served.
    private actor Line {
        private var busy = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func enter() async {
            guard busy else { busy = true; return }
            await withCheckedContinuation { waiting.append($0) }
        }

        func leave() {
            if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
        }
    }
}
