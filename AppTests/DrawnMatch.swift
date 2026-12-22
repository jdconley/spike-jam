import CoreGraphics
import Foundation
import RealityKit
import simd
import SpikeArt
import SpikeCore
import Testing
@testable import SpikeJam

/// What's drawn against what the match says: real matches, bot against bot, through the client loop and the scene
/// a phone draws, a 120 Hz frame at a time.
@MainActor
final class DrawnMatch {
    struct Landing {
        var reason: PointReason
        var judged: SIMD3<Float>
        /// Where the ball is first drawn on the floor, and where it lies once the point is over.
        var touch: SIMD3<Float>?
        var rest: SIMD3<Float>?
        var slammed = false
    }

    private(set) var landings: [Landing] = []
    let scene: CourtScene
    private let client: LocalClientLoop

    init(_ settings: MatchSettings) {
        let view = ARView(frame: CGRect(x: 0, y: 0, width: 400, height: 200), cameraMode: .nonAR, automaticallyConfigureSession: false)
        scene = CourtScene(arView: view)
        client = LocalClientLoop(state: GameState(settings: settings))
    }

    func play(seconds: Double, hz: Double = 120) {
        var now = 1000.0
        _ = client.advance(to: now)
        var landing: Landing?
        var flight: Flight?
        for _ in 0..<Int(seconds * hz) where client.current.phase != .matchOver {
            let before = client.current.ball
            now += 1 / hz
            let events = client.advance(to: now)
            let s = client.current
            for e in events {
                switch e {
                case .point(_, let reason):
                    if let f = flight ?? before {
                        let p = f.position(at: f.endTime)
                        landing = Landing(reason: reason, judged: [p.x, p.y, p.z], touch: landing?.touch)
                    }
                default: break
                }
            }
            if s.ball != nil { flight = s.ball }
            scene.update(prev: client.previous, cur: s, alpha: client.alpha, realTime: client.realTime)
            if let b = scene.ballPosition {
                if landing != nil {
                    if landing!.touch == nil, b.y <= SceneMapping.ballRadius + 0.005 { landing!.touch = b }
                    if case .deadBall = s.phase { landing!.rest = b }
                    if scene.slam != nil { landing!.slammed = true }
                } else if s.pending?.kind == nil, s.phase == .rally, b.y <= SceneMapping.ballRadius + 0.005 {
                    landing = Landing(reason: .kill, judged: .zero, touch: b)
                }
            }
            if case .deadBall = s.phase {} else if s.phase != .rally, let l = landing {
                landings.append(l)
                landing = nil
                flight = nil
            }
        }
    }
}
