import Foundation
import SpikeCore

/// Something that happened in the match, with the ball flights around it, so the feel layer
/// (haptics and sound) can tell how hard the touch was: the ball coming in and the ball going out.
struct FeltEvent: Equatable, Sendable {
    var event: GameEvent
    var incoming: Flight?
    var outgoing: Flight?
}

/// What's drawn and felt each frame: the live match, always (the match itself slows down, `SlowTime`),
/// with the real time gone by for what moves at its own speed, like the camera.
@MainActor
final class Presentation {
    struct Frame {
        /// The play time drawn.
        var time: Double
        /// Real seconds since the last frame.
        var dt: Double
        var events: [FeltEvent]
    }

    /// The longest a frame counts for, after a stall.
    static let longest = 0.1

    private var lastReal: Double?

    /// Takes the client loop's frame: `prev`, `cur`, `alpha`, `realTime` and the events of its steps.
    func frame(prev: GameState, cur: GameState, alpha: Double, realTime: Double, events: [GameEvent]) -> Frame {
        // A guest's clock can be moved back a little.
        let dt = min(max(realTime - (lastReal ?? realTime), 0), Self.longest)
        lastReal = realTime
        return Frame(time: SceneMapping.renderTime(prev: prev, cur: cur, alpha: alpha), dt: dt,
                     events: events.map { FeltEvent(event: $0, incoming: prev.ball, outgoing: cur.ball) })
    }

    func reset() { lastReal = nil }
}
