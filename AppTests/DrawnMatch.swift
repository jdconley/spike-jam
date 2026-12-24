import CoreGraphics
import Foundation
import RealityKit
import simd
import SpikeArt
import SpikeCore
import Testing
@testable import SpikeJam

/// What's drawn against what the match says: real matches, bots or a human who's often late, through the client loop and the scene
/// a phone draws, a 120 Hz frame at a time.
@MainActor
final class DrawnMatch {
    struct Contact {
        var kind: Reach.Kind
        var side: TeamSide
        /// From the ball's skin to each palm that plays it, on the frame nearest the touch.
        var gaps: [Float]
        /// How far the player is drawn from where the match has them.
        var step: Float
        var lowest: Float
        /// It's a great dig, with its effect waiting to lay them out.
        var isBig = false
    }

    struct Landing {
        var reason: PointReason
        var judged: SIMD3<Float>
        /// Where the ball is first drawn on the floor, and where it lies once the point is over.
        var touch: SIMD3<Float>?
        var rest: SIMD3<Float>?
        var slammed = false
    }

    private(set) var contacts: [Contact] = []
    private(set) var landings: [Landing] = []
    /// The furthest anyone's place, against where the match has them, moves from one frame to the next.
    private(set) var fastest: Float = 0
    /// Each bot's serve: how far the ball goes up from the hand before it's struck, and the most it moves in a frame.
    private(set) var tosses: [(rise: Float, jump: Float)] = []
    /// While a ball waits for a human who's late: from its skin to the nearest palm.
    private(set) var waits: [Float] = []
    /// The most a ball in play moves from one frame to the next beyond what its speed takes it.
    private(set) var leap: Float = 0
    /// The furthest any ball goes back on its way from a pass, a dig or a set, on the floor.
    private(set) var back: Float = 0
    /// How far the ball moves on the frame each human's serve is struck.
    private(set) var struck: [Float] = []
    /// Frames a digger's laid out in.
    private(set) var dives = 0
    private var offs: [AthleteID: SIMD3<Float>] = [:]
    let scene: CourtScene
    private let client: LocalClientLoop
    private let plays: BigPlayDirector?
    private let cameras: CameraDirector

    /// With `skill`, a human that good plays for the home side.
    init(_ settings: MatchSettings, skill: Float? = nil) {
        let view = ARView(frame: CGRect(x: 0, y: 0, width: 400, height: 200), cameraMode: .nonAR, automaticallyConfigureSession: false)
        scene = CourtScene(arView: view)
        var human = skill.map { SimHuman(id: soloHuman, team: .home, skill: $0, seed: settings.seed) }
        client = LocalClientLoop(state: GameState(settings: settings, humans: human.map { [$0.slot] } ?? [])) { s, _ in
            step(&s, inputs: human?.inputs(for: s) ?? [])
        }
        cameras = CameraDirector(ownership: HumanOwnership(human: soloHuman, side: .home))
        plays = settings.bigPlays == .off ? nil : BigPlayDirector(pool: EffectPool())
        plays?.attach(to: scene.root)
        cameras.reset(to: client.current)
    }

    func play(seconds: Double, hz: Double = 120) {
        var now = 1000.0
        _ = client.advance(to: now)
        var landing: Landing?
        var waiting: [(kind: Reach.Kind, id: AthleteID, tick: Int)] = []
        var flight: Flight?
        var toss: [SIMD3<Float>] = []
        var last: (at: SIMD3<Float>, drawn: Double)?
        var prior: Flight?
        var tossed: SIMD3<Float>?
        var way: (start: Double, from: SIMD3<Float>, far: Float)?
        for _ in 0..<Int(seconds * hz) where client.current.phase != .matchOver {
            let before = client.current.ball
            now += 1 / hz
            let events = client.advance(to: now)
            let s = client.current
            for e in events {
                switch e {
                case .served(let id): waiting.append((.serve, id, s.tick))
                case .touched(let k, let id, _): waiting.append((Reach.Kind(k)!, id, s.tick))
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
            if let plays {
                _ = cameras.frame(for: s, events: events, dt: 1 / hz) { base in
                    plays.frame(s, realTime: client.realTime, scene: scene, base: base, localSide: .home, size: CGSize(width: 400, height: 200))
                }
            }
            for (id, rig) in scene.rigs {
                guard let m = s.motion[id], let b = client.previous.motion[id], rig.entity.isEnabled else { continue }
                let at = SceneMapping.lerp(b.pos, m.pos, Float(client.alpha))
                let off = rig.entity.position - [at.x, rig.entity.position.y, at.z]
                fastest = max(fastest, simd_distance(off, offs[id] ?? off))
                offs[id] = off
            }
            let drawn = SceneMapping.renderTime(prev: client.previous, cur: s, alpha: client.alpha) / Tuning.dt
            if s.phase == .rally, s.ball != nil, before != nil, let b = scene.ballPosition {
                let f = s.ball!, time = drawn * Tuning.dt
                if before!.startTime != f.startTime { prior = before }
                // The last of one that's coming down gets ahead (`BallFall`).
                if let last, s.pending?.kind != nil || time < f.endTime - 4 * Tuning.dt {
                    // The drawing's a tick behind: just after a touch it's still on the flight before.
                    let old = time < f.startTime + Tuning.dt ? prior : nil
                    let speed = max(f.velocity(at: time).length, old.map { $0.velocity(at: min(time, $0.endTime)).length } ?? 0)
                    leap = max(leap, simd_distance(b, last.at) - speed * Float((drawn - last.drawn) * Tuning.dt))
                }
                last = (b, drawn)
                if time >= f.startTime, let id = s.lastTouch, let kind = scene.reaches[id]?.kind ?? (way?.start == f.startTime ? .pass : nil),
                   kind == .pass || kind == .set {
                    if way?.start != f.startTime { way = (f.startTime, b, 0) }
                    let end = f.position(at: f.endTime), to = SIMD3(end.x - way!.from.x, 0, end.z - way!.from.z)
                    if simd_length(to) > 0.5 {
                        let far = simd_dot(b - way!.from, simd_normalize(to))
                        back = max(back, way!.far - far)
                        way!.far = max(way!.far, far)
                    }
                }
                if let p = s.pending, p.owner != nil, let k = p.kind, k == .receive || k == .dig || k == .set || k == .attack,
                   drawn >= Double(p.tick), let id = p.athlete, let rig = scene.rigs[id] {
                    waits.append(Reach.Kind(k)!.hands.map { simd_distance(rig.handPosition($0), b) - SceneMapping.ballRadius }.min()!)
                }
            } else {
                last = nil
            }
            if s.ball != nil, let from = tossed, let b = scene.ballPosition { struck.append(simd_distance(from, b)) }
            tossed = s.serveToss == nil ? nil : scene.ballPosition
            dives += scene.rigs.values.count { $0.entity.isEnabled && $0.currentPose == .dive }
            if let b = scene.ballPosition {
                if case .preServe = s.phase {
                    toss.append(b)
                } else if !toss.isEmpty {
                    let up = toss.suffix(80) + [b]
                    tosses.append((up.map(\.y).max()! - up.map(\.y).min()!, zip(up, up.dropFirst()).map(simd_distance).max()!))
                    toss = []
                }
                for w in waiting where drawn >= Double(w.tick) - 0.26 {
                    let rig = scene.rigs[w.id]!, m = s.motion[w.id]!
                    contacts.append(Contact(kind: w.kind, side: w.id.team,
                                            gaps: w.kind.hands.map { simd_distance(rig.handPosition($0), b) - SceneMapping.ballRadius },
                                            step: hypot(rig.entity.position.x - m.pos.x, rig.entity.position.z - m.pos.z),
                                            lowest: rig.entity.position.y,
                                            isBig: scene.held[w.id]?.pose == .dive && rig.currentPose != .dive))
                }
                waiting.removeAll { drawn >= Double($0.tick) - 0.26 }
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
