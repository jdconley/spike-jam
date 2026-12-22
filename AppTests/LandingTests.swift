import CoreGraphics
import Foundation
import RealityKit
import simd
import SpikeArt
import SpikeCore
import Testing
@testable import SpikeJam

/// The court that's drawn is the court the ball is judged on, and the ball is seen to come down on the spot it was
/// called in or out at.
@MainActor
@Suite(.serialized) struct LandingTests {
    private func flat(_ p: SIMD3<Float>) -> SIMD2<Float> { [p.x, p.z] }

    private func scene() -> CourtScene {
        CourtScene(arView: ARView(frame: CGRect(x: 0, y: 0, width: 400, height: 200), cameraMode: .nonAR, automaticallyConfigureSession: false))
    }

    /// The outer edges of the boundary lines are the simulation's bounds.
    @Test func linesAreTheBounds() {
        #expect(scene().court.length == 2 * Court.halfLength && scene().court.width == 2 * Court.halfWidth)
        for size in [SceneMapping.courtSize, [16, 8]] {
            var box = BoundingBox.empty
            for line in CourtModel(size: size).entity.children where line.name == "line" {
                let b = line.visualBounds(relativeTo: nil)
                // The attack lines' dashes go on past the sidelines.
                if b.extents.x > 1 || b.extents.z > 1 { box = box.union(b) }
            }
            #expect(simd_distance(flat(box.min), -size / 2) < 1e-3 && simd_distance(flat(box.max), size / 2) < 1e-3, "\(box)")
        }
    }

    /// Whole matches, frame by frame: every ball that lands is first seen on the floor where it was judged, and
    /// is left there.
    @Test(arguments: [(GameType.mens, Tempo.fast), (.womens, .faster), (.mens, .stupidFast)])
    func matchesLandWhereJudged(game: GameType, tempo: Tempo) {
        var settings = MatchSettings()
        settings.gameType = game
        settings.tempo = tempo
        settings.seed = 3
        let m = DrawnMatch(settings)
        m.play(seconds: 150)
        #expect(m.landings.count > 8)
        for l in m.landings {
            guard let rest = l.rest, let touch = l.touch else { Issue.record("not drawn: \(l)"); continue }
            #expect(simd_distance(flat(rest), flat(l.judged)) < 0.01, "\(l)")
            #expect(rest.y == SceneMapping.ballRadius)
            // One the net stopped drops from there.
            if l.judged.y < 0.5 { #expect(simd_distance(flat(touch), flat(l.judged)) < 0.05, "\(l)") }
        }
    }

    /// Close calls, just inside, on and just outside each line, whatever part of a tick they land on: the call is
    /// right, and so is where the ball is seen to land.
    @Test func closeCalls() {
        let scene = scene()
        let hl = Court.halfLength, hw = Court.halfWidth
        let from = Vec3(x: 0, y: 2.6, z: 0)
        for off in [Float(-0.05), 0, 0.05] {
            for line in [Vec2(x: hl + off, z: 2), Vec2(x: -hl - off, z: -2), Vec2(x: 5, z: hw + off), Vec2(x: -5, z: -hw - off)] {
                #expect(Court.isIn(line) == (off <= 0), "\(line)")
                for part in [0.1, 0.5, 0.9] {
                    var s = GameState(settings: MatchSettings())
                    s.phase = .rally
                    s.tick = 600
                    s.step = 600
                    let start = s.time, seconds = (30 + part) * Tuning.dt
                    let f = Flight.make(from: from, to: line.atHeight(0), duration: seconds, startTime: start)
                    s.ball = f
                    s.pending = PendingContact(kind: nil, team: .home, athlete: nil, tick: 631, reason: off <= 0 ? .kill : .attackError)
                    var seen: SIMD3<Float>?
                    for _ in 0..<40 {
                        let prev = s
                        s.tick += 1
                        s.step += 1
                        if s.tick == 631 {
                            s.ball = nil
                            s.pending = nil
                            s.phase = .deadBall(untilTick: 900)
                        }
                        for a in [0.0, 0.25, 0.5, 0.75] {
                            scene.update(prev: prev, cur: s, alpha: a)
                            guard seen == nil, let b = scene.ballPosition, b.y <= SceneMapping.ballRadius + 1e-3 else { continue }
                            seen = b
                        }
                    }
                    guard let seen else { Issue.record("never landed \(line)"); continue }
                    #expect(simd_distance(flat(seen), [line.x, line.z]) < 0.02, "\(line) \(part) \(seen)")
                    #expect(off == 0 || Court.isIn(Vec2(x: seen.x, z: seen.z)) == Court.isIn(line), "\(line) \(part) \(seen)")
                    #expect(simd_distance(flat(scene.ballPosition!), [line.x, line.z]) < 1e-3)
                }
            }
        }
    }

    /// The call says why a ball that landed out scored, and what the error was.
    @Test func theCallInWords() {
        let out = Vec3(x: 5, y: 0, z: 5.5), inside = Vec3(x: 5, y: 0, z: 1), close = Vec3(x: 8.6, y: 0, z: 1)
        func words(_ reason: PointReason, _ error: (TouchKind, TouchError)?, _ at: Vec3) -> String? {
            Officiating.words(winner: .home, reason: reason, error: error.map { (kind: $0.0, team: .away, error: $0.1) }, landing: at)
        }
        #expect(words(.kill, (.block, .tooled), out) == "OFF THE BLOCK AND OUT")
        #expect(words(.kill, (.dig, .shank), out) == "OFF THE DIG AND OUT")
        #expect(words(.ace, (.receive, .shank), out) == "OFF THE PASS AND OUT")
        #expect(words(.attackError, (.attack, .out), out) == "OUT")
        #expect(words(.serviceError, (.serve, .out), out) == "OUT")
        #expect(words(.serviceError, (.serve, .net), inside) == "INTO THE NET")
        #expect(words(.attackError, (.attack, .net), inside) == "INTO THE NET")
        #expect(words(.kill, nil, inside) == nil)
        #expect(words(.kill, nil, close) == "JUST IN")
    }

    /// Every point of real matches whose ball landed out says so on screen, and nothing that landed in does.
    @Test func everyOutIsExplained() {
        var said: [String: Int] = [:]
        for seed in UInt64(1)...3 {
            let rig = WindowRig()
            let hud = HUDModel(human: soloHuman, ownership: rig.ownership)
            var ball: Flight?
            playSolo(seed: seed, seconds: 300) { s, events, _ in
                var f = HUDModel.Frame(live: s, view: rig.view)
                f.events = events
                hud.update(f)
                if events.contains(where: { if case .point = $0 { true } else { false } }), let b = ball {
                    let end = b.position(at: b.endTime), text = hud.call?.text
                    #expect(Court.isIn(end.xz) != (text?.hasSuffix("OUT") ?? false), "\(end) \(text ?? "nothing")")
                    said[text ?? "", default: 0] += 1
                }
                if let b = s.ball { ball = b }
            }
        }
        #expect(said["OFF THE DIG AND OUT"] ?? 0 > 0 && said["OUT"] ?? 0 > 0, "\(said)")
    }
}
