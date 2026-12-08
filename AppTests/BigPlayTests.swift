import CoreGraphics
import Foundation
import RealityKit
import simd
import SpikeCore
import SpikeNet
import Testing
@testable import SpikeJam

private let dt = Tuning.dt
private let phone = CGSize(width: 874, height: 402)

/// Real big plays to draw, found once (`BigPlayStaging`).
@MainActor
enum Staged {
    private static var found: [String: BigPlayStaging] = [:]

    static func play(_ k: BigPlay.Kind, team: TeamSide? = .home, human: TeamSide = .home, slams: Bool = true) -> BigPlayStaging {
        let key = "\(k) \(team.map { "\($0)" } ?? "any") \(human) \(slams)"
        if let s = found[key] { return s }
        var settings = MatchSettings()
        // Its rallies are longer, so there are more of every kind.
        settings.gameType = .womens
        let s = BigPlayStaging.find(k, settings: settings, team: team, human: human, slams: slams)!
        found[key] = s
        return s
    }
}

/// A match drawn frame by frame as the match view draws it.
@MainActor
final class Drawing {
    let client: LocalClientLoop
    let ownership: HumanOwnership
    let cameras: CameraDirector
    let presentation = Presentation()
    let scene: CourtScene
    let plays: BigPlayDirector
    let pool: EffectPool
    var now = 1000.0
    var shot = CameraDirector.wideSideline
    var base = CameraDirector.wideSideline
    var events: [GameEvent] = []
    let hz: Double
    let kind: BigPlay.Kind
    /// They take a while to make, so the tests share them, as a phone's matches do its drawing.
    private static var shared: (view: ARView, scene: CourtScene, pool: EffectPool)?

    private static func make() -> (view: ARView, scene: CourtScene, pool: EffectPool) {
        let view = ARView(frame: CGRect(origin: .zero, size: phone), cameraMode: .nonAR, automaticallyConfigureSession: false)
        let pool = EffectPool()
        for id in EffectID.allCases {
            let e = pool.effect(id) as! PooledEffect
            while e.makeMore() {}
        }
        return (view, CourtScene(arView: view), pool)
    }

    private let view: ARView

    init(_ s: BigPlayStaging, side: TeamSide = .home, hz: Double = 60, reduceMotion: Bool = false, fresh: Bool = false, own: EffectPool? = nil) {
        client = s.client()
        kind = s.kind
        self.hz = hz
        ownership = HumanOwnership(human: soloHuman, side: side)
        cameras = CameraDirector(ownership: ownership)
        cameras.aspect = Float(phone.width / phone.height)
        cameras.reduceMotion = { reduceMotion }
        let drawing = own.map { (ARView(frame: CGRect(origin: .zero, size: phone), cameraMode: .nonAR, automaticallyConfigureSession: false), $0) }
            .map { (view: $0.0, scene: CourtScene(arView: $0.0), pool: $0.1) } ?? (fresh ? Self.make() : Self.shared ?? Self.make())
        if !fresh, own == nil { Self.shared = drawing }
        (view, scene, pool) = drawing
        plays = BigPlayDirector(pool: pool)
        plays.attach(to: scene.root)
        plays.reduceMotion = { reduceMotion }
        _ = client.advance(to: now)
        cameras.reset(to: client.current)
    }

    var s: GameState { client.current }

    func frame() {
        now += 1 / hz
        events = client.advance(to: now)
        draw()
    }

    /// Draws `state`, or the client's.
    func draw(_ state: GameState? = nil) {
        let live = state ?? s
        ownership.observe(events, in: live)
        let f = presentation.frame(prev: client.previous, cur: live, alpha: client.alpha, realTime: client.realTime, events: events)
        scene.update(prev: client.previous, cur: live, alpha: client.alpha, realTime: client.realTime)
        shot = cameras.frame(for: live, events: events, dt: f.dt) { base in
            self.base = base
            return self.plays.frame(live, realTime: self.client.realTime, scene: self.scene, base: base,
                                    localSide: self.ownership.localSide, size: phone)
        }
    }

    /// Until its play starts (not another before it). False if it never does.
    func toPlay() -> Bool {
        for _ in 0..<Int(10 * hz) {
            frame()
            if plays.play?.kind == kind { return true }
            // What another play before it called for.
            _ = plays.takeCues()
            _ = plays.takePulses()
        }
        return false
    }

    var parts: [ModelEntity] { Self.models(pool.root) }

    /// The models drawn under `e`.
    static func models(_ e: Entity) -> [ModelEntity] {
        guard e.isEnabled else { return [] }
        return [e as? ModelEntity].compactMap { $0 } + e.children.flatMap { models($0) }
    }

    static func count(_ e: Entity) -> Int { 1 + e.children.reduce(0) { $0 + count($1) } }
}

/// A kind each pool's effects are drawn for.
private func kind(for e: EffectID) -> BigPlay.Kind {
    switch e {
    case .campfire: .campfireAce
    case .pancake: .pancake
    case .paperPlane: .rollKill
    case .sneaky: .dumpKill
    default:
        BigPlay.Kind.allCases.first { BigPlayEffects.effects($0.pool).contains(e) }!
    }
}

private func play(_ k: BigPlay.Kind, bits: UInt32 = 0, start: Int = 600, team: TeamSide = .home) -> BigPlay {
    BigPlay(kind: k, athlete: AthleteID(team: team, index: 2), spot: Vec2(x: 4, z: 1), bits: bits, startStep: start, steps: k.steps,
            returnSteps: k.endsPoint ? 0 : Tuning.bigPlayReturnSteps)
}

// MARK: - Words and effects

@MainActor
@Suite struct BigPlayPoolTests {
    /// The spec's table, word for word.
    @Test func wordsAreTheSpecs() {
        let spec: [BigPlay.Kind: [String]] = [
            .kill: ["KILL!", "THUMP!", "BANG!"],
            .bounce: ["BOUNCE!", "BOUNCETOWN!"],
            .tipKill: ["TIP!", "DINK!"],
            .rollKill: ["ROLL SHOT!"],
            .toolKill: ["TOOL!", "WIPE!", "SWIPE!"],
            .dumpKill: ["DUMP!"],
            .stuff: ["ROOF!", "STUFF!", "HOUSE!"],
            .blockTouch: ["TOUCH!"],
            .ace: ["ACE!"],
            .campfireAce: ["CAMPFIRE!", "SEAM!"],
            .dig: ["DIG!", "EASY!"],
            .pancake: ["PANCAKE!"],
            .butter: ["BUTTER!", "NECTAR!", "SAUCE!", "SMOOTHIE!"],
        ]
        for k in BigPlay.Kind.allCases {
            #expect(BigPlayWords.words(k) == spec[k])
            // Every word comes up.
            let came = Set((0..<200).map { BigPlayWords.word(play(k, bits: UInt32($0) << 16)) })
            #expect(came == Set(spec[k]!))
        }
        #expect(BigPlayWords.dime == "DIME!")
    }

    /// The spec's other table.
    @Test func effectsAreTheSpecs() {
        let spec: [BigPlay.Kind.Pool: [EffectID]] = [
            .power: [.crater, .comet, .comic, .floorCam, .confetti],
            .soft: [.feather, .paperPlane, .sneaky, .bubble],
            .tool: [.pinball, .wobble, .ricochet],
            .stuff: [.brickWall, .giantHands, .gate, .underNetCam],
            .touch: [.sparks, .glass],
            .ace: [.lightning, .bullseye, .dizzy],
            .dig: [.skid, .echo, .ripple, .ballCam],
            .butter: [.goldenDrip, .halo, .gem, .ribbon],
        ]
        for pool in BigPlay.Kind.Pool.allCases { #expect(BigPlayEffects.effects(pool) == spec[pool]) }
        #expect(Set(spec.values.joined()).union([.campfire, .pancake]) == Set(EffectID.allCases))
        for k in BigPlay.Kind.allCases where k != .pancake && k != .campfireAce {
            let came = Set((0..<400).map { BigPlayEffects.pick(play(k, bits: UInt32($0))) })
            #expect(came == Set(spec[k.pool]!))
        }
    }

    /// CAMPFIRE! always shows the campfire, and nothing else does; PANCAKE! the pancake.
    @Test func wordsWithTheirOwnEffects() {
        for roll in UInt32(0)..<60 {
            for k in BigPlay.Kind.allCases {
                let p = play(k, bits: roll << 16 | roll * 7)
                for still in [false, true] {
                    let e = BigPlayEffects.pick(p, reduceMotion: still)
                    #expect((e == .campfire) == (BigPlayWords.word(p) == "CAMPFIRE!"))
                    #expect((e == .pancake) == (BigPlayWords.word(p) == "PANCAKE!"))
                }
            }
        }
    }

    /// With Reduce Motion nothing that moves the camera is picked, and there's still a choice.
    @Test func reduceMotionPicks() {
        for k in BigPlay.Kind.allCases {
            let came = Set((0..<400).map { BigPlayEffects.pick(play(k, bits: UInt32($0) << 16 | UInt32($0)), reduceMotion: true) })
            #expect(came.allSatisfy { !$0.movesCamera && $0 != .gate })
            if k != .pancake { #expect(came.count > 1) }
        }
        #expect(EffectID.allCases.filter(\.movesCamera) == [.comet, .floorCam, .underNetCam, .ballCam, .gem])
    }

    /// Through whole matches a pool never repeats its effect, with Reduce Motion too, and every pool gets
    /// its turn.
    @Test func neverTwiceRunning() {
        var pools: Set<BigPlay.Kind.Pool> = [], plays = 0
        for seed in UInt64(1)...3 {
            var settings = MatchSettings()
            settings.seed = seed
            settings.bigPlays = .all
            var sim = SimHuman(id: soloHuman, team: .home, skill: 0.9, seed: seed)
            var s = GameState(settings: settings, humans: [sim.slot])
            var last: [BigPlay.Kind.Pool: (EffectID, EffectID)] = [:]
            while s.phase != .matchOver {
                for case .bigPlay(let p) in step(&s, inputs: sim.inputs(for: s)) {
                    let now = (BigPlayEffects.pick(p), BigPlayEffects.pick(p, reduceMotion: true))
                    if let was = last[p.kind.pool], p.kind != .pancake {
                        #expect(was.0 != now.0 && was.1 != now.1)
                    }
                    last[p.kind.pool] = now
                    pools.insert(p.kind.pool)
                    plays += 1
                }
            }
        }
        #expect(plays > 60 && pools.count >= 7)
    }

    /// Two phones on a lossy link show the same word and effect for every play, and a banner only once the
    /// host has confirmed it.
    @Test func twoPhonesAgree() {
        var settings = MatchSettings()
        settings.seed = 5
        settings.bigPlays = .all
        let net = SimNetwork(seed: 5)
        let host = net.endpoint()
        let server = ServerLoop(settings: settings, transport: host)
        var shown: [[Int: String]] = [[:], [:]]
        var phones: [(loop: PredictingClientLoop, hud: HUDModel)] = []
        for k in 0..<2 {
            let end = net.endpoint()
            net.setLink(k == 0 ? .perfect : .init(oneWayDelay: 0.03, jitter: 0.01, loss: 0.01), between: end.id, and: host.id)
            let human = server.admit(end.id, team: k == 0 ? .home : .away)
            let sim = SimBox(SimHuman(id: human, team: k == 0 ? .home : .away, skill: 0.9, seed: UInt64(k + 1)))
            let loop = PredictingClientLoop(transport: end, server: host.id, human: human, settings: server.state.settings,
                                            startStep: server.state.step)
            loop.inputSource = { sim.sim.inputs(for: $0) }
            let ownership = HumanOwnership(human: human, side: k == 0 ? .home : .away)
            phones.append((loop, HUDModel(human: human, ownership: ownership)))
        }
        var now = 0.0, words = 0, early = 0
        while now < 220 {
            now += 1.0 / 60
            net.advance(to: now)
            server.tick(now: now)
            net.advance(to: now)
            for k in 0..<2 {
                let loop = phones[k].loop, hud = phones[k].hud
                let events = loop.advance(to: now)
                hud.ownership.observe(events, in: loop.current)
                if let p = loop.current.bigPlay {
                    shown[k][p.startStep] = "\(p.kind) \(BigPlayWords.word(p)) \(BigPlayEffects.pick(p))"
                }
                var f = HUDModel.Frame(live: loop.current, events: events, time: loop.realTime)
                f.confirmed = loop.current.bigPlay.map { loop.isConfirmed($0) } ?? false
                let was = hud.bigWord?.serial
                hud.update(f)
                if let w = hud.bigWord, w.serial != was {
                    words += 1
                    let p = loop.current.bigPlays.newest
                    #expect(p.map { BigPlayWords.word($0) } == w.text)
                    if let p, loop.current.bigPlay != nil, !loop.isConfirmed(p) { early += 1 }
                }
            }
        }
        let both = Set(shown[0].keys).intersection(shown[1].keys)
        #expect(both.count > 15 && both.count >= shown[0].count - 2)
        for step in both { #expect(shown[0][step] == shown[1][step]) }
        #expect(words > 30 && early == 0)
    }
}

// MARK: - The set's push

@MainActor
@Suite struct BigPlayInputTests {
    /// No push sends a tap: the one who's lit gets it, and it's not a butter set however good; the same
    /// touch pushed to them is.
    @Test func butterNeedsAnAim() {
        var butters = [false: 0, true: 0], got = 0
        for k in 0..<3 {
            for pushed in [false, true] {
                var m = Moment.opening(.set, "aimed \(k)", difficulty: .easy) { s in
                    s.notes.passQuality > 0.8 && s.rallyCount % 3 == k && Int(s.tick) > 400
                }
                m.s.settings.bigPlays = .all
                let rig = PlayRig(m)
                let w = rig.w
                let lit = rig.pad.choice!.hitter!
                // A push that means the one who's lit.
                let map = AimPad.hitters(rig.s, team: .home)
                let d = map.first { $0.value == lit }?.key
                #expect(d != nil)
                let t = rig.clock(w.contactTime)
                if pushed, let d {
                    rig.down(.aim, at: max(rig.now, t - 0.3))
                    rig.push(.aim, d, at: max(rig.now, t - 0.25))
                }
                rig.down(.action, at: t)
                rig.up(.action, at: t + 0.02)
                if pushed { rig.up(.aim, at: t + 0.02) }
                #expect(rig.sink.actions == [pushed ? .setTo(contact: w.id, hitter: lit) : .tap(contact: w.id)])
                rig.go(for: 0.1)
                #expect(rig.judged[w.id] == .perfect)
                if rig.s.pending?.kind == .attack {
                    #expect(rig.s.pending?.athlete == lit)
                    got += 1
                }
                if rig.s.bigPlays.newest?.kind == .butter { butters[pushed]! += 1 }
            }
        }
        #expect(got >= 4)
        #expect(butters[false] == 0 && butters[true]! > 0)
    }
}

// MARK: - Drawing

@MainActor
@Suite struct BigPlayDrawingTests {
    /// `unslammed`: a kill of yours not hard enough to slam.
    enum How: CaseIterable { case yours, theirs, still, unslammed }

    /// Every effect, all through a real play of yours, of the other team's, and with Reduce Motion: it draws
    /// something, makes nothing new, never hides the ball, keeps it in the picture, flashes nothing more than
    /// three times a second, and has taken everything away again before control comes back.
    @Test(arguments: EffectID.allCases, How.allCases)
    func everyEffect(id: EffectID, how: How) {
        guard how != .still || !id.needsCamera, how != .unslammed || kind(for: id) == .kill else { return }
        let d = how == .theirs ? Drawing(Staged.play(kind(for: id), team: .away, human: .away))
            : Drawing(Staged.play(kind(for: id), slams: how != .unslammed), reduceMotion: how == .still)
        d.plays.forced = id
        #expect(d.toPlay())
        guard let p = d.plays.play else { return }
        let made = Drawing.count(d.pool.root)
        #expect(d.plays.effect == id && p.kind == kind(for: id))
        var shown: [ObjectIdentifier: Bool] = [:], turned: [ObjectIdentifier: [Int]] = [:], lines: (turn: Double?, at: [Int]) = (nil, []), big: [Int] = []
        var drawnFrames = 0, hidden = 0, out = 0, frames = 0, most = 0, close = 0, behind = 0, flying = 0
        var gone = (frames: 0, behind: 0, inside: 0, out: 0)
        let over = p.kind.endsPoint ? p.endStep : p.startStep + p.steps + p.returnSteps / 2
        while d.s.bigPlay != nil, frames < 200 {
            frames += 1
            let parts = d.parts
            most = max(most, parts.count)
            if !parts.isEmpty || !d.plays.screen.isClear { drawnFrames += 1 }
            // What comes on, and when.
            let on = Set(parts.filter { $0.name.hasPrefix("fx") }.map(ObjectIdentifier.init))
            for e in parts {
                let id = ObjectIdentifier(e)
                guard on.contains(id), shown[id] != true else { continue }
                // Something big, again: whichever piece it is, it's one light going on and off.
                if turned[id] != nil, big.last != frames, e.visualBounds(relativeTo: nil).extents.max() > 0.7 { big.append(frames) }
                turned[id, default: []].append(frames)
            }
            shown = shown.mapValues { _ in false }
            for id in on { shown[id] = true }
            if let l = d.plays.screen.lines, l.turn != lines.turn { lines = (l.turn, lines.at + [frames]) }
            #expect(parts.allSatisfy { $0.transformMatrix(relativeTo: nil).isFinite })
            if d.s.step > over { #expect(parts.isEmpty && d.plays.screen.isClear, "\(id) past \(over)") }
            #expect(d.shot.position.y > 0.05 && d.shot.fov > 5 && d.shot.fov < 90, "\(id)")
            let ball = d.scene.ballPosition
            // A slammed ball is on its way out of the arena: in the picture for a moment as it goes.
            let flung = d.scene.isFlung
            if flung { flying += 1 }
            #expect(ball != nil || flung)
            if let ball, flying < 7 {
                if covered(ball, from: d.shot, by: parts) { hidden += 1 }
                if d.plays.weight == 1 {
                    close += 1
                    if behindSomeone(ball, from: d.shot.position, d) { behind += 1 }
                }
                let at = d.shot.project(ball, aspect: Float(phone.width / phone.height))
                // The usual shot lets a ball shanked far off the court go.
                if how != .still, at.map({ abs($0.x) > 0.95 || abs($0.y) > 0.95 }) ?? true { out += 1 }
                let screen = ScreenProjector(shot: d.shot, size: phone).point(ball)!
                if let spot = d.plays.screen.spotlight { #expect(hypot(spot.center.x - screen.x, spot.center.y - screen.y) < spot.radius - 10) }
                if let l = d.plays.screen.lines, !flung { #expect(hypot(l.center.x - screen.x, l.center.y - screen.y) < l.inner * phone.height * 0.5) }
            }
            if flying >= 7, d.plays.weight == 1 {
                // Where it was slammed, then.
                gone.frames += 1
                let spot = SIMD3<Float>(p.spot.x, SceneMapping.ballRadius, p.spot.z)
                if behindSomeone(spot, from: d.shot.position, d) { gone.behind += 1 }
                if d.scene.rigs.values.contains(where: { $0.entity.isEnabled && simd_distance($0.entity.position + [0, 1, 0], d.shot.position) < 0.5 }) { gone.inside += 1 }
                let at = d.shot.project(spot, aspect: Float(phone.width / phone.height))
                if at.map({ abs($0.x) > 1 || abs($0.y) > 1 }) ?? true { gone.out += 1 }
            }
            d.frame()
        }
        #expect(frames > 40 && drawnFrames > 20)
        #expect(p.slams == (flying > 0))
        #expect(p.slams == (p.kind == .kill && how != .unslammed))
        #expect(hidden <= 1, "\(id) \(how): the ball behind it \(hidden) of \(frames) frames")
        #expect(behind <= close / 5, "\(id) \(how): a player in front of the ball \(behind) of \(close) frames")
        if flying > 0, gone.frames > 0 {
            // From the floor, looking up after it is looking away from there, for a moment.
            #expect(gone.inside == 0 && gone.behind <= gone.frames / 5 && (id == .floorCam || gone.out == 0), "\(id) \(how): \(gone)")
        }
        #expect(out == 0, "\(id) \(how): the ball out of the picture \(out) of \(frames) frames")
        for at in turned.values + [lines.at, big] {
            for i in at.indices where i + 3 < at.count { #expect(at[i + 3] - at[i] >= 60, "\(id) flashes") }
        }
        #expect(Drawing.count(d.pool.root) == made)
        #expect(d.plays.isClear && d.plays.play == nil && d.parts.isEmpty)
        for rig in d.scene.rigs.values { #expect(rig.armWobble == 0 && rig.handScale == 1) }
    }

    /// Whether a solid piece is between the camera and the ball's middle.
    private func covered(_ ball: SIMD3<Float>, from shot: CameraShot, by parts: [ModelEntity]) -> Bool {
        parts.contains { e in
            guard e.name != EffectKit.clearName, !isGhost(e), let mesh = e.model?.mesh else { return false }
            let toLocal = e.transformMatrix(relativeTo: nil).inverse
            func local(_ p: SIMD3<Float>) -> SIMD3<Float> {
                let v = toLocal * SIMD4(p, 1)
                return [v.x, v.y, v.z]
            }
            let a = local(shot.position), b = local(ball), d = b - a
            for model in mesh.contents.models {
                for part in model.parts {
                    let at = part.positions.elements
                    guard let index = part.triangleIndices?.elements else { continue }
                    for i in stride(from: 0, to: index.count - 2, by: 3) {
                        let p = at[Int(index[i])], q = at[Int(index[i + 1])], r = at[Int(index[i + 2])]
                        let e1 = q - p, e2 = r - p, h = simd_cross(d, e2), k = simd_dot(e1, h)
                        // An outline's near side isn't drawn.
                        guard abs(k) > 1e-9, e.name != "outline" || k < 0 else { continue }
                        let s = a - p, u = simd_dot(s, h) / k
                        guard u >= 0, u <= 1 else { continue }
                        let x = simd_cross(s, e1), v = simd_dot(d, x) / k
                        guard v >= 0, u + v <= 1 else { continue }
                        let t = simd_dot(e2, x) / k
                        if t > 0, t < 0.97 { return true }
                    }
                }
            }
            return false
        }
    }

    /// Whether a player stands between the camera and the ball.
    private func behindSomeone(_ ball: SIMD3<Float>, from: SIMD3<Float>, _ d: Drawing) -> Bool {
        d.scene.rigs.values.contains { rig in
            guard rig.entity.isEnabled, rig.currentPose != .dive else { return false }
            let feet = rig.entity.position, way = ball - from
            let flat = way * [1, 0, 1]
            let t = simd_dot((feet - from) * [1, 0, 1], flat) / max(simd_length_squared(flat), 0.01)
            guard t > 0, t < 0.97 else { return false }
            let p = from + way * t
            return hypot(p.x - feet.x, p.z - feet.z) < 0.2 && p.y > feet.y + 0.1 && p.y < feet.y + rig.heightM
        }
    }

    private func isGhost(_ e: Entity) -> Bool {
        var at: Entity? = e
        while let x = at {
            if x.name == "ghost" { return true }
            at = x.parent
        }
        return false
    }

    /// A play a correction takes back ends at once, effect, camera and all; one it turns into another starts
    /// over as that; and one it only moves a little goes on.
    @Test func corrected() {
        let d = Drawing(Staged.play(.butter))
        #expect(d.toPlay())
        for _ in 0..<20 { d.frame() }
        #expect(!d.parts.isEmpty && d.plays.weight > 0.9 && d.shot != d.base)
        var moved = d.s
        moved.bigPlays.newest!.startStep -= 1
        let effect = d.plays.effect
        d.events = []
        d.draw(moved)
        #expect(d.plays.effect == effect && !d.parts.isEmpty)
        var other = d.s
        other.bigPlays.newest!.bits &+= 1
        d.draw(other)
        #expect(d.plays.play?.bits == other.bigPlays.newest!.bits && !d.parts.isEmpty)
        #expect(d.plays.effect == BigPlayEffects.pick(other.bigPlays.newest!) && d.plays.effect != effect)
        #expect(Set(d.pool.root.children.filter(\.isEnabled).map(\.name)).count == 1)
        var none = d.s
        none.bigPlays.newest = nil
        d.draw(none)
        #expect(d.parts.isEmpty && d.plays.play == nil && d.plays.isClear)
        #expect(d.shot == d.base)
    }

    /// A phone that joins in the middle of a play draws it from there, ball and all.
    @Test(arguments: [BigPlay.Kind.kill, .dig])
    func joinedLate(k: BigPlay.Kind) {
        let first = Drawing(Staged.play(k))
        #expect(first.toPlay())
        for _ in 0..<(k.endsPoint ? 80 : 30) { first.frame() }
        let d = Drawing(BigPlayStaging(kind: k, state: first.s, inputs: [:]), fresh: true)
        d.frame()
        #expect(d.plays.effect == first.plays.effect && abs(d.plays.u - first.plays.u) < 0.05)
        if k.endsPoint, d.plays.play?.slams == false {
            #expect(hypot(d.scene.ballPosition!.x - d.plays.play!.spot.x, d.scene.ballPosition!.z - d.plays.play!.spot.z) < 0.05)
        } else {
            #expect(d.scene.ballPosition != nil || d.scene.isFlung)
        }
        #expect(!d.plays.takeCues().contains(.whoosh))
    }

    /// A clock that goes back, as a guest's can, into an effect that had ended: it's on again, and its sounds
    /// aren't heard twice. And from after the play, too.
    @Test(arguments: [EffectID.halo, .echo, .comet])
    func rewound(id: EffectID) {
        let d = Drawing(Staged.play(kind(for: id)))
        d.plays.forced = id
        #expect(d.toPlay())
        guard let p = d.plays.play else { return }
        func at(_ age: Double) {
            var s = d.s
            s.step = p.startStep + Int(age)
            s.bigPlays.newest = p
            _ = d.plays.frame(s, realTime: Double(s.step) * dt, scene: d.scene, base: d.base, localSide: .home, size: phone)
        }
        let life = Double(EffectStage.life(p))
        _ = d.plays.takeCues()
        at(life * 0.4)
        #expect(!d.parts.isEmpty)
        at(life + 1)
        if p.returnSteps > 0 { #expect(d.parts.isEmpty && d.plays.play != nil) }
        at(life * 0.6)
        #expect(!d.parts.isEmpty)
        at(Double(p.steps + p.returnSteps) + 2)
        #expect(d.parts.isEmpty && d.plays.play == nil)
        at(life * 0.5)
        #expect(!d.parts.isEmpty && d.plays.effect == id)
        #expect(!d.plays.takeCues().contains(.whoosh))
        d.plays.end()
        #expect(d.plays.isClear)
        // Asked for anything while it isn't on, an effect does nothing.
        let e = d.pool.effect(id)
        e.frame(0.5)
        var points: [SIMD3<Float>] = []
        e.subjects(&points)
        #expect(e.shot(0.5) == nil && points.isEmpty && !e.root.isEnabled)
    }

    /// A correction that makes another play of it isn't heard or felt again.
    @Test func heardOnce() {
        let d = Drawing(Staged.play(.butter))
        #expect(d.toPlay())
        #expect(d.plays.takeCues().contains(.whoosh))
        d.frame()
        var other = d.s
        other.bigPlays.newest!.kind = .dig
        other.bigPlays.newest!.startStep -= 4
        d.events = []
        d.draw(other)
        #expect(d.plays.play?.kind == .dig && !d.parts.isEmpty)
        #expect(d.plays.takeCues().isEmpty)
        var once = PlayLatch()
        let p = play(.dig), moved = play(.butter, start: p.startStep + 9), next = play(.kill, start: p.startStep + 70)
        let a = ContactID(raw: 7), b = ContactID(raw: 8), c = ContactID(raw: 9)
        #expect(once.starts(p, a) && !once.starts(p, a) && !once.starts(moved, b) && once.starts(next, c))
        #expect(once.lands(next, c) && !once.lands(next, c))
        // On the same flight it's the same play, however much later it's to come down.
        let again = once.starts(play(.stuff, start: next.startStep + 50), c)
        #expect(!again)
    }

    /// A block touch that turns out a stuff has had its thump: no second one as it lands.
    @Test func touchTurnedStuff() {
        let d = Drawing(Staged.play(.blockTouch))
        #expect(d.toPlay())
        let p = d.plays.play!, at = d.s.step
        #expect(d.plays.takeCues().contains(.boom))
        var heard: [Sounds.Cue] = []
        for step in stride(from: at + 2, to: at + 150, by: 1) {
            var s = d.s
            s.step = step
            s.bigPlays.newest = BigPlay(kind: .stuff, athlete: p.athlete, spot: p.spot, bits: p.bits, startStep: at + 34, steps: 108, returnSteps: 0)
            s.pending = nil
            s.phase = .deadBall(untilTick: s.tick + 500)
            _ = d.plays.frame(s, realTime: Double(step) * dt, scene: d.scene, base: d.base, localSide: .home, size: phone)
            heard += d.plays.takeCues()
        }
        #expect(!heard.contains(.boom) && !heard.contains(.whoosh))
    }

    /// Left in the middle of a play, a match frees its scene, whose effects the next match then takes over;
    /// a last frame of the one that was left does nothing to them.
    @Test(arguments: [EffectID.wobble, .skid, .halo], [false, true])
    func leftMidPlay(id: EffectID, tidily: Bool) {
        let pool = EffectPool()
        weak var scene: CourtScene?
        var old: BigPlayDirector?
        autoreleasepool {
            let d = Drawing(Staged.play(kind(for: id)), own: pool)
            d.plays.forced = id
            #expect(d.toPlay())
            for _ in 0..<12 { d.frame() }
            #expect(!d.parts.isEmpty)
            if tidily {
                d.plays.detach()
                #expect(pool.isClear && pool.root.parent == nil && d.plays.isClear)
            }
            scene = d.scene
            old = d.plays
        }
        #expect(scene == nil)
        let next = Drawing(Staged.play(kind(for: id)), own: pool)
        #expect(pool.isClear && pool.root.parent === next.scene.root)
        next.plays.forced = id
        #expect(next.toPlay())
        for _ in 0..<12 { next.frame() }
        #expect(!next.parts.isEmpty)
        // The old one's last frame, and its stop, after the new one's begun.
        let count = next.parts.count
        old?.forced = nil
        var another = next.s
        another.bigPlays.newest!.bits &+= 1
        _ = old?.frame(another, realTime: next.client.realTime, scene: next.scene, base: next.base, localSide: .home, size: phone)
        old?.detach()
        #expect(next.parts.count == count && pool.root.parent === next.scene.root)
        #expect(pool.root.children.filter(\.isEnabled).map(\.name) == ["effect-\(id.rawValue)"])
    }

    /// Effects made in parts go on being made after a rally comes between.
    @Test func madeAfterARally() {
        let pool = EffectPool()
        var s = GameState(settings: MatchSettings())
        s.settings.bigPlays = .all
        for frame in 0..<900 {
            s.phase = frame % 7 < 5 ? .huddle(untilTick: 9999) : .rally
            pool.prepare(s, CameraDirector.wideSideline)
        }
        #expect(pool.isComplete)
        // All of it: there's nothing left to make.
        for id in EffectID.allCases { #expect((pool.effect(id) as? PooledEffect)?.makeMore() == false, "\(id)") }
        s.phase = .rally
        pool.prepare(s, CameraDirector.wideSideline)
        #expect(pool.isClear)
    }

    /// The effects are made once for every match, one at a time between rallies, each drawn unseen under the
    /// floor; none with big plays off, and none in the middle of a rally.
    @Test func madeBetweenRallies() {
        let pool = EffectPool()
        var s = GameState(settings: MatchSettings())
        s.settings.bigPlays = .off
        for _ in 0..<200 { pool.prepare(s, CameraDirector.wideSideline) }
        #expect(pool.count == 0)
        s.settings.bigPlays = .all
        s.phase = .rally
        for _ in 0..<200 { pool.prepare(s, CameraDirector.wideSideline) }
        #expect(pool.count == 0)
        s.phase = .huddle(untilTick: 600)
        let here = Entity(), director = BigPlayDirector(pool: pool)
        director.attach(to: here)
        var frames = 0
        while !pool.isComplete, frames < 300 {
            let before = pool.count
            pool.prepare(s, CameraDirector.wideSideline)
            frames += 1
            #expect(pool.count <= before + 1)
            if frames <= EffectPool.firstFrame { #expect(pool.count == 0, "the first frames are the match's") }
            for e in Drawing.models(pool.root) { #expect(e.visualBounds(relativeTo: nil).max.y < -0.1) }
        }
        #expect(pool.isComplete && frames < 250)
        for _ in 0..<20 { pool.prepare(s, CameraDirector.wideSideline) }
        #expect(pool.isClear)
        let count = Drawing.count(pool.root)
        // The next match's director has the same ones.
        let next = BigPlayDirector(pool: pool), other = Entity()
        next.attach(to: other)
        for _ in 0..<200 { pool.prepare(s, CameraDirector.wideSideline) }
        #expect(Drawing.count(pool.root) == count && pool.root.parent === other)
    }

    /// The winners cheer and the two by the ball can't believe it, only once the point is down and for good.
    @Test func reactions() {
        let d = Drawing(Staged.play(.kill))
        #expect(d.toPlay())
        func reactions(_ p: BigPlay?, _ t: Double = 3) -> [AthleteID: SceneMapping.PoseChoice] {
            d.plays.react(d.s, realTime: t, confirmed: p)
            return d.plays.reactions.poses
        }
        let p = d.s.bigPlay!
        #expect(reactions(p).isEmpty, "still falling")
        while d.s.phase == .rally { d.frame() }
        #expect(d.s.bigPlay != nil)
        #expect(reactions(nil).isEmpty)
        let r = reactions(p)
        #expect(r.filter { $0.value.pose == .celebrate }.keys.allSatisfy { $0.team == .home } && r.filter { $0.value.pose == .celebrate }.count == 6)
        #expect(r.filter { $0.value.pose == .handsOnHead }.count == 2)
        #expect(reactions(p, 3.2).keys == r.keys && reactions(p, 3.2) != r)
        // Over isn't the same as for good: on a guest's phone the host may still take the point back.
        while d.s.bigPlay != nil { d.frame() }
        #expect(d.s.phase != .rally)
        #expect(reactions(nil).isEmpty)
        #expect(!reactions(p).isEmpty)
        while !{ if case .huddle = d.s.phase { true } else { d.s.phase == .matchOver } }() { d.frame() }
        if d.s.phase != .matchOver { #expect(reactions(p).isEmpty) }
    }

    /// Its sounds: a whoosh and a thump, a swell in the middle of a rally, and the effect's own once.
    @Test(arguments: [BigPlay.Kind.kill, .dig])
    func cues(k: BigPlay.Kind) {
        let d = Drawing(Staged.play(k))
        d.plays.forced = k == .kill ? .crater : .ripple
        #expect(d.toPlay())
        var cues = d.plays.takeCues()
        #expect(cues.first == .whoosh)
        if k == .kill { #expect(!cues.contains(.boom) && !cues.contains(.effect(.crater))) }
        while d.s.bigPlay != nil {
            d.frame()
            cues += d.plays.takeCues()
        }
        #expect(cues.filter { $0 == .whoosh }.count == 1 && cues.filter { $0 == .boom || $0 == .smack }.count == 1)
        #expect(cues.filter { $0 == .fly }.count == (k == .kill ? 1 : 0) && cues.contains(.ooh) == (k == .kill))
        #expect(cues.filter { $0 == .effect(k == .kill ? .crater : .ripple) }.count == 1)
        #expect(cues.contains(.crowd(level: 0.8)) == (k == .dig))
    }
}

extension simd_float4x4 {
    var isFinite: Bool {
        [columns.0, columns.1, columns.2, columns.3].allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.w.isFinite }
    }
}

// MARK: - The camera

@MainActor
@Suite struct BigPlayCameraTests {
    /// In fast, held, and all the way back before the return is over.
    @Test func inAndBack() {
        for k in BigPlay.Kind.allCases {
            let p = play(k)
            let end = Double(p.steps + p.returnSteps)
            #expect(BigPlayCamera.weight(p, age: -1) == 0 && BigPlayCamera.weight(p, age: 0) == 0)
            #expect(BigPlayCamera.weight(p, age: 0.16 / dt) > 0.97, "in within a sixth of a second")
            #expect(BigPlayCamera.weight(p, age: Double(p.steps) * 0.7) == 1)
            #expect(BigPlayCamera.weight(p, age: end - 1) < 0.02 && BigPlayCamera.weight(p, age: end) == 0)
            var last: Float = 1
            for age in stride(from: Double(p.steps) * 0.8, through: end, by: 1) {
                let w = BigPlayCamera.weight(p, age: age)
                #expect(w <= last && last - w < 0.1, "eased")
                last = w
            }
        }
    }

    /// Through whole matches: whenever there's something to aim, the camera is right where it would be
    /// without the play, looking over the net.
    @Test(arguments: [TeamSide.home, .away])
    func backBeforeControl(side: TeamSide) {
        var plays = 0, checked = 0
        for k in [BigPlay.Kind.dig, .butter, .blockTouch] {
            let d = Drawing(Staged.play(k, team: nil, human: side), side: side)
            #expect(d.toPlay())
            for _ in 0..<(8 * 60) {
                let on = d.s.bigPlay
                if let on, on.startStep == d.plays.play?.startStep, on.startStep == d.s.step { plays += 1 }
                if on == nil {
                    #expect(d.shot == d.base || d.cameras.kind == .killFinish || d.events.contains { if case .point = $0 { true } else { false } } || d.s.phase != .rally)
                    if !d.ownership.open.isEmpty, d.s.phase == .rally {
                        checked += 1
                        #expect(d.shot == d.base)
                        #expect(simd_dot(d.shot.basis.forward, [side.dir, 0, 0]) > 0.7)
                    }
                }
                d.frame()
            }
        }
        #expect(checked > 100)
    }

    /// In the middle of a rally it stays on your side of the net, looking over it, whoever made the play;
    /// but for a camera's own effect.
    @Test(arguments: [TeamSide.home, .away])
    func staysOnYourSide(side: TeamSide) {
        var seen = 0
        for k in [BigPlay.Kind.dig, .butter, .blockTouch] {
            for team in [side, k == .dig ? side.other : side] {
                let d = Drawing(Staged.play(k, team: team, human: side), side: side)
                d.plays.forced = BigPlayEffects.effects(k.pool).first { !$0.movesCamera }
                #expect(d.toPlay())
                while d.s.bigPlay != nil, d.s.bigPlay?.startStep == d.plays.play?.startStep {
                    #expect(d.shot.position.x * side.dir < 0, "\(k) by \(team)")
                    #expect(simd_dot(d.shot.basis.forward, [side.dir, 0, 0]) > 0.5)
                    #expect(d.shot.position.y > 0.2 && d.shot.position.x.isFinite)
                    seen += 1
                    d.frame()
                    if d.plays.play == nil { break }
                }
            }
        }
        #expect(seen > 300)
    }

    /// Reduce Motion: no flight, no punch-in and no shake, only the usual shot; the effect and the slow
    /// motion are still there.
    @Test(arguments: [BigPlay.Kind.kill, .dig, .stuff, .butter])
    func reduceMotion(k: BigPlay.Kind) {
        let d = Drawing(Staged.play(k), reduceMotion: true)
        #expect(d.toPlay())
        var frames = 0, drawn = 0
        while d.s.bigPlay != nil {
            #expect(d.shot == d.base && d.plays.weight == 0)
            #expect(d.plays.effect.map { !$0.needsCamera } ?? true)
            if !d.parts.isEmpty || !d.plays.screen.isClear { drawn += 1 }
            #expect([.behind, .receive, .serve].contains(d.cameras.kind))
            frames += 1
            d.frame()
        }
        #expect(frames > 40 && drawn > 20)
    }

    /// A kill that's a big play gets its own shot, not the punch-in; with big plays off, the punch-in and the
    /// shake are as they were.
    @Test func thePunchIn() {
        let d = Drawing(Staged.play(.kill))
        d.plays.forced = .crater
        var finished = false, shaken = false
        #expect(d.toPlay())
        while d.s.bigPlay != nil {
            if d.cameras.kind == .killFinish { finished = true }
            if d.events.contains(where: { if case .point(_, .kill) = $0 { true } else { false } }) { shaken = true }
            d.frame()
        }
        #expect(!finished && shaken)
        // A kill in a match with them off, played through from a second and a half before it.
        var settings = MatchSettings()
        settings.gameType = .womens
        settings.bigPlays = .off
        settings.seed = 1
        var sim = SimHuman(id: soloHuman, team: .home, skill: 0.92, seed: 1)
        var s = GameState(settings: settings, humans: [sim.slot])
        var states = [s], done: [Int: [PlayerInput]] = [:]
        func play() -> [GameEvent] {
            let inputs = sim.inputs(for: s)
            if !inputs.isEmpty { done[s.step] = inputs }
            return step(&s, inputs: inputs)
        }
        var killed = false
        while !killed, s.phase != .matchOver {
            killed = play().contains { if case .point(.home, .kill) = $0 { true } else { false } }
            states.append(s)
        }
        #expect(killed)
        let e = Drawing(BigPlayStaging(kind: .kill, state: states[max(0, states.count - 90)], inputs: done))
        var punched = false
        for _ in 0..<120 {
            e.frame()
            #expect(e.s.bigPlay == nil && e.plays.play == nil)
            if e.cameras.kind == .killFinish { punched = true }
        }
        #expect(punched)
    }
}

// MARK: - The HUD

@MainActor
@Suite struct BigPlayHUDTests {
    private func rig() -> (WindowRig, HUDModel) {
        let rig = WindowRig()
        let hud = HUDModel(human: soloHuman, ownership: rig.ownership)
        hud.layout = phoneLayouts[1]
        return (rig, hud)
    }

    private func update(_ hud: HUDModel, _ rig: WindowRig, _ events: [GameEvent] = [], confirmed: Bool = true, ball: SIMD3<Float>? = nil) {
        var f = HUDModel.Frame(live: rig.s, events: events, view: rig.view)
        f.confirmed = confirmed
        f.ball = ball
        hud.update(f)
    }

    /// In the middle of a rally the word is up from the touch, at once in a solo match and once the host has
    /// confirmed it on two phones, and gone before control returns.
    @Test func theWordInARally() {
        let (rig, hud) = rig()
        let p = play(.butter, bits: 2 << 16, start: rig.s.step)
        rig.s.bigPlays.newest = p
        update(hud, rig, confirmed: false)
        #expect(hud.bigWord == nil)
        update(hud, rig)
        #expect(hud.bigWord?.text == "SAUCE!" && hud.bigWord?.pool == .butter)
        let serial = hud.bigWord?.serial
        for _ in 0..<(p.steps + p.returnSteps - HUDModel.wordOut - 1) {
            rig.wait(1)
            update(hud, rig)
            #expect(hud.bigWord?.serial == serial, "up once")
        }
        rig.wait(1)
        update(hud, rig)
        #expect(hud.bigWord == nil && rig.s.bigPlay != nil)
        rig.wait(1)
        update(hud, rig)
        #expect(hud.bigWord == nil)
    }

    /// Its way out is over before control is back, after the shortest return too; and confirmed only then, a
    /// word isn't shown at all.
    @Test func theWordIsGoneForControl() {
        #expect(Double(HUDModel.wordOut) * dt > HUDModel.wordOutSeconds + 0.05)
        for back in [18, Tuning.bigPlayReturnSteps] {
            for late in [false, true] {
                let (rig, hud) = rig()
                var p = play(.butter, start: rig.s.step)
                p.steps = 24
                p.returnSteps = back
                rig.s.bigPlays.newest = p
                update(hud, rig, confirmed: !late)
                #expect((hud.bigWord != nil) == !late)
                rig.wait(24 + back - HUDModel.wordOut)
                update(hud, rig)
                #expect(hud.bigWord == nil && rig.s.bigPlay != nil)
            }
        }
    }

    /// A grade runs its time through a big play, on screen where it came up but off the word and the ball.
    @Test func gradesStay() {
        for layout in phoneLayouts {
            for k in [BigPlay.Kind.butter, .dig, .pancake, .blockTouch] {
                for y in stride(from: CGFloat(0.15), through: 0.85, by: 0.1) {
                    let (rig, hud) = rig()
                    hud.layout = layout
                    let w = rig.open(.set, 5, athlete: rig.home(.z2), inTicks: 20)
                    rig.ownership.observe([.judged(w.id, .perfect)], in: rig.s)
                    rig.s.bigPlays.newest = play(k, start: rig.s.step)
                    let shot = CameraDirector.wideSideline, b = shot.basis, t = tanf(shot.fov * .pi / 360)
                    for step in 0..<40 {
                        // Wherever it came up: all over the screen, the word and the ball included.
                        if step > 0 {
                            hud.flashes[0].at = CGPoint(x: layout.size.width * CGFloat(step % 8 + 1) / 9, y: layout.size.height * CGFloat(step / 8 + 1) / 6)
                        }
                        var f = HUDModel.Frame(live: rig.s, events: step == 0 ? [.judged(w.id, .perfect)] : [],
                                               view: ScreenProjector(shot: shot, size: layout.size))
                        f.ball = shot.position + (b.forward + b.up * Float(1 - 2 * y) * t) * 12
                        hud.update(f)
                        #expect(hud.flashes.map(\.text) == ["PERFECT"])
                        guard let flash = hud.flashes.first, let word = hud.bigWord else { continue }
                        let box = CGRect(x: flash.at.x - HUDModel.flashHalf + 8, y: flash.at.y - 8, width: 2 * HUDModel.flashHalf - 16, height: 16)
                        #expect(!box.intersects(HUDModel.wordRect(word, layout.size)), "\(k) \(y)")
                        #expect(hypot(flash.at.x - layout.size.width / 2, flash.at.y - y * layout.size.height) > 40, "\(k) \(y) on the ball")
                        #expect(flash.at.x >= HUDModel.flashHalf && flash.at.x <= layout.size.width - HUDModel.flashHalf && flash.at.y > HUDLayout.topBand)
                        rig.wait(1)
                    }
                    rig.wait(20)
                    update(hud, rig)
                    #expect(hud.flashes.isEmpty)
                }
            }
        }
    }

    /// A point's word comes as the ball lands, and stays a moment into the dead ball; no second banner with
    /// it, and ON FIRE waits for it.
    @Test func theWordOfAPoint() {
        let (rig, hud) = rig()
        rig.s.bigPlays.newest = play(.kill, bits: 1 << 16, start: rig.s.step)
        update(hud, rig)
        #expect(hud.bigWord == nil, "still falling")
        rig.wait(50)
        rig.s.phase = .deadBall(untilTick: rig.s.tick + 150)
        update(hud, rig, [.point(.home, .kill), .fire(rig.home(.z4), on: true)])
        #expect(hud.bigWord?.text == "THUMP!" && hud.banner == nil)
        rig.wait(58 + HUDModel.wordLinger - 1)
        update(hud, rig)
        #expect(hud.bigWord?.text == "THUMP!" && hud.banner == nil)
        rig.wait(1)
        update(hud, rig)
        #expect(hud.bigWord == nil && hud.banner?.text == "ON FIRE")
        // With nothing to wait, no banner of its own comes late.
        let (again, other) = self.rig()
        again.s.bigPlays.newest = play(.kill, start: again.s.step)
        again.s.phase = .deadBall(untilTick: again.s.tick + 300)
        update(other, again, [.point(.home, .kill)])
        #expect(other.bigWord != nil)
        again.wait(108 + HUDModel.wordLinger + 1)
        update(other, again)
        #expect(other.bigWord == nil && other.banner == nil)
        // A kill that's no big play has its banner.
        rig.s.bigPlays.newest = nil
        rig.wait(200)
        update(hud, rig, [.point(.away, .kill)])
        #expect(hud.bigWord == nil && hud.banner?.text == "KILL")
    }

    /// On two phones a point's word waits for the host; if that comes after the play, it's the point that
    /// brings it. One taken back never had one.
    @Test func confirmedLate() {
        let (rig, hud) = rig()
        rig.s.bigPlays.newest = play(.stuff, start: rig.s.step)
        rig.wait(60)
        rig.s.phase = .deadBall(untilTick: rig.s.tick + 300)
        update(hud, rig, confirmed: false)
        #expect(hud.bigWord == nil)
        rig.wait(80)
        update(hud, rig, confirmed: false)
        #expect(hud.bigWord == nil && rig.s.bigPlay == nil)
        update(hud, rig, [.point(.home, .block)], confirmed: false)
        #expect(hud.bigWord?.text == "ROOF!" && hud.banner == nil)
        rig.s.bigPlays.newest = nil
        update(hud, rig)
        #expect(hud.bigWord == nil)
    }

    /// Nothing to aim and nothing in the way until the play is over.
    @Test func noAimingMeanwhile() {
        let (rig, hud) = rig()
        rig.open(.set, 5, athlete: rig.home(.z2), inTicks: 200)
        update(hud, rig)
        #expect(hud.prompt == Prompt.set && !hud.setLabels.isEmpty && hud.tip != nil && hud.ring != nil)
        rig.s.bigPlays.newest = play(.dig, start: rig.s.step)
        update(hud, rig)
        #expect(hud.prompt == nil && hud.setLabels.isEmpty && hud.tip == nil && hud.ring == nil && hud.arrowAt == nil && hud.landing == nil)
        rig.wait(play(.dig).steps + play(.dig).returnSteps)
        update(hud, rig)
        #expect(rig.s.bigPlay == nil && hud.prompt == Prompt.set && hud.ring != nil)
    }

    /// The word never sits on the ball, on an SE either.
    @Test func theWordIsOffTheBall() {
        for layout in phoneLayouts {
            for k in BigPlay.Kind.allCases {
                for y in stride(from: CGFloat(0.1), through: 0.9, by: 0.1) {
                    let (rig, hud) = rig()
                    hud.layout = layout
                    rig.s.bigPlays.newest = play(k, start: rig.s.step)
                    if k.endsPoint { rig.s.phase = .deadBall(untilTick: rig.s.tick + 300) }
                    var f = HUDModel.Frame(live: rig.s, view: ScreenProjector(shot: CameraDirector.wideSideline, size: layout.size))
                    // A point in the world that lands there on screen.
                    let shot = CameraDirector.wideSideline, b = shot.basis, t = tanf(shot.fov * .pi / 360)
                    f.ball = shot.position + (b.forward + b.up * Float(1 - 2 * y) * t) * 12
                    hud.update(f)
                    let w = hud.bigWord!
                    let box = HUDModel.wordRect(w, layout.size)
                    #expect(!box.contains(CGPoint(x: layout.size.width / 2, y: y * layout.size.height)), "\(k) \(y)")
                    #expect(box.minY >= 0 && box.maxY <= layout.size.height && box.minX >= 0 && box.width <= layout.size.width)
                    #expect(abs(w.tilt) >= 2 && abs(w.tilt) <= 9)
                }
            }
        }
    }

    /// A perfect pass flashes DIME! by the passer, with no slow motion and no banner.
    @Test func dime() {
        let (rig, hud) = rig()
        let passer = rig.home(.z5)
        update(hud, rig, [.dime(passer)])
        #expect(hud.flashes.map(\.text) == ["DIME!"] && hud.flashes[0].dime)
        let head = rig.view.point(rig.s.motion[passer]!.pos, height: rig.s.rosters[0][passer].heightM)!
        #expect(hypot(hud.flashes[0].at.x - head.x, hud.flashes[0].at.y - head.y) < 60)
        #expect(hud.bigWord == nil && hud.banner == nil)
        rig.wait(Int(HUDModel.dimeSeconds * 60) + 1)
        update(hud, rig)
        #expect(hud.flashes.isEmpty)
    }

    /// The result waits for the play that won the match, which plays out: the match goes on being stepped.
    @Test func theResultWaits() {
        let staged = Staged.play(.kill)
        var s = staged.state
        // One point from winning it.
        s.score.points[TeamSide.home.rawValue] = s.settings.pointsToWin - 1
        s.score.points[TeamSide.away.rawValue] = 0
        let client = BigPlayStaging(kind: .kill, state: s, inputs: staged.inputs).client()
        var now = 100.0, waited = 0
        _ = client.advance(to: now)
        while !MatchHost.isOver(client.current), now < 130 {
            now += 1.0 / 60
            _ = client.advance(to: now)
            if client.current.phase == .matchOver, client.current.bigPlay != nil { waited += 1 }
        }
        #expect(client.current.phase == .matchOver && client.current.bigPlay == nil)
        #expect(waited > 40)
        #expect(client.current.slow.rate(atStep: client.realTime / dt) == 1)
    }

    /// A new match has nothing of the last one's.
    @Test func startsOver() {
        let (rig, hud) = rig()
        rig.s.bigPlays.newest = play(.dig, start: rig.s.step)
        update(hud, rig)
        #expect(hud.bigWord != nil)
        hud.startOver()
        #expect(hud.bigWord == nil)
    }
}

// MARK: - Settings and feel

@MainActor
@Suite struct BigPlaySettingsTests {
    @Test func storedDefaultingToAll() {
        let name = "BigPlaySettingsTests.\(UUID())"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        #expect(FeelSettings.bigPlaysKey == "match.bigPlays")
        #expect(FeelSettings.bigPlays(in: d) == .all)
        d.set("pointsOnly", forKey: "match.bigPlays")
        #expect(FeelSettings.bigPlays(in: d) == .pointsOnly)
        d.set("whatever", forKey: "match.bigPlays")
        #expect(FeelSettings.bigPlays(in: d) == .all)
    }

    /// The choice goes into the match, solo and hosted; a match nobody plays has points only.
    @Test func intoTheMatch() {
        #expect(StartChoices().matchSettings(seed: 1).bigPlays == .all)
        for mode in BigPlayMode.allCases {
            var c = StartChoices()
            c.bigPlays = mode
            #expect(c.matchSettings(seed: 1).bigPlays == mode)
            let host = HostSession(identity: NetIdentity(nickname: "Kong Koala", token: 1), settings: c.matchSettings(seed: 1), advertise: false)
            #expect(host.room(for: nil).bigPlays == mode)
            #expect(host.start()?.own.predicted.settings.bigPlays == mode)
            host.close()
        }
        #expect(MatchMode.autoplay.settings.bigPlays == .pointsOnly)
        #expect(LaunchOptions(arguments: ["-demo", "assist"]).demoSettings.bigPlays == .all)
        #expect(Set(BigPlayMode.allCases.map { StartChoices.name($0) }).count == 3)
    }

    /// The host's choice survives the wire, in the welcome and the lobby's room; a room from a phone on an
    /// older build is still understood (it's how it says it can't play).
    @Test func onTheWire() throws {
        for mode in BigPlayMode.allCases {
            var s = MatchSettings()
            s.bigPlays = mode
            let d = try Wire.encode(.welcome(human: HumanID(raw: 2), settings: s, startStep: 5))
            guard case .welcome(_, let got, _) = try Wire.decode(d) else { Issue.record("not a welcome"); return }
            #expect(got.bigPlays == mode)
            let room = Room(host: "Kong Koala", gameType: .mens, tempo: .fast, difficulty: .easy, bigPlays: mode, players: [], started: false, refused: "no")
            #expect(LobbyMessage.decode(LobbyMessage.room(room).encoded()) == .room(room))
            // An older host's has no such key.
            let json = String(decoding: LobbyMessage.room(room).encoded().dropFirst(), as: UTF8.self)
            let old = json.replacingOccurrences(of: "\"bigPlays\":\"\(mode.rawValue)\",", with: "")
                .replacingOccurrences(of: ",\"bigPlays\":\"\(mode.rawValue)\"", with: "")
            #expect(!old.contains("bigPlays"))
            guard case .room(let r)? = LobbyMessage.decode(Data([LobbyMessage.format]) + Data(old.utf8)) else { Issue.record("not a room"); return }
            #expect(r.bigPlays == .off && r.refused == "no")
        }
    }

    @Test func launchFlag() {
        let o = LaunchOptions(arguments: ["app", "-demo", "assist", "-bigplay", "kill", "crater", "-hold", "0.6"])
        #expect(o.bigPlay == .kill && o.effect == .crater && o.hold == 0.6)
        #expect(LaunchOptions(arguments: ["-bigplay", "pancake"]).bigPlay == .pancake)
        #expect(LaunchOptions(arguments: ["-bigplay", "pancake"]).effect == nil)
        #expect(LaunchOptions(arguments: ["-bigplay", "stuff", "-hold", "1"]).effect == nil)
        #expect(LaunchOptions(arguments: ["-bigplay", "nonsense"]).bigPlay == nil)
        #expect(LaunchOptions(arguments: []).bigPlay == nil)
    }

    @Test func thumps() {
        let rig = WindowRig()
        func pulses(_ e: GameEvent) -> [Haptics.Pulse] { Haptics.pulses(for: [FeltEvent(event: e)], ownership: rig.ownership, in: rig.s) }
        #expect(pulses(.bigPlay(play(.dig))) == [.init(style: .heavy, intensity: 1)])
        #expect(pulses(.bigPlay(play(.dig, team: .away))) == [.init(style: .heavy, intensity: 0.7)])
        // A point's comes as it lands.
        #expect(pulses(.bigPlay(play(.kill))).isEmpty)
        #expect(pulses(.point(.home, .ace)) == [.init(style: .heavy, intensity: 1)])
    }

    /// Every sound is there, short, not loud, starts and ends quietly, and hisses no more than the arguments do.
    @Test func sounds() {
        let made = Synth.bigPlays()
        #expect(made.count == EffectID.allCases.count + 4)
        for (name, x) in made {
            #expect(x.allSatisfy { $0.isFinite && abs($0) <= 0.8 }, "\(name)")
            #expect(x.count > Int(0.2 * Synth.rate) && x.count <= Int(1.2 * Synth.rate), "\(name)")
            #expect(abs(x.first!) < 0.1 && abs(x.last!) < 0.02, "\(name) \(x.first!) \(x.last!)")
            #expect(Synth.hissiness(x) < 0.07, "\(name) \(Synth.hissiness(x))")
            #expect(x.contains { abs($0) > 0.3 }, "\(name)")
        }
        // Their own group, and they dip with slow time; the swell is the crowd's.
        for c in [Sounds.Cue.whoosh, .boom, .smack, .fly, .effect(.pinball)] { #expect(c.group == .bigPlays && c.dips) }
        #expect(Sounds.filter([.whoosh, .boom, .effect(.gem), .crowd(level: 1)], enabled: [.crowd]) == [.crowd(level: 1)])
        #expect(SoundGroup.bigPlays.title == "Big plays")
    }
}
