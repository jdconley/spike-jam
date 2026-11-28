import Foundation
import simd
import SpikeCore
import Testing
@testable import SpikeJam

/// Landscape viewports: an iPad (4:3), an iPhone SE (667×375) and an iPhone 17 Pro (874×402).
private let aspects: [Float] = [4.0 / 3.0, 667.0 / 375.0, 874.0 / 402.0]

/// Steps a solo match (`local` is the human side) and hands every state and its events to `visit`.
private func play(local: TeamSide, seed: UInt64, seconds: Double, _ visit: (GameState, [GameEvent]) -> Void) {
    var settings = MatchSettings()
    settings.seed = seed
    settings.humanSides = [local]
    var s = GameState(settings: settings)
    for _ in 0..<Int(seconds * Double(Tuning.stepsPerSecond)) {
        let events = step(&s, inputs: [])
        visit(s, events)
        if s.phase == .matchOver { break }
    }
}

@MainActor
@Suite struct CameraDirectorTests {
    /// Spec §4.4: during an owned serve or attack window, every corner of the opponent court
    /// projects inside the viewport, on every screen shape.
    @Test func aimKeepsOpponentCourtVisible() {
        for local in TeamSide.allCases {
            let director = CameraDirector()
            var seen: [AimWindow: Int] = [:]
            playSolo(local: local, seed: 7, seconds: 150) { s, events, ownership in
                director.ownership = ownership
                guard let window = ownership.aimWindow(in: s) else { return }
                seen[window, default: 0] += 1
                for aspect in aspects {
                    director.aspect = aspect
                    let shot = director.shot(for: s, events: events)
                    for corner in CameraDirector.courtCorners(local.other) {
                        guard let p = shot.project(corner, aspect: aspect) else {
                            Issue.record("\(window) corner \(corner) is behind the camera")
                            return
                        }
                        #expect(abs(p.x) <= 1 && abs(p.y) <= 1, "\(window) at \(aspect): corner \(corner) at \(p)")
                    }
                }
            }
            #expect(seen[.serve, default: 0] > 0)
            #expect(seen[.attack, default: 0] > 0)
        }
    }

    /// Review Focus 5: on an SE and a 17 Pro, the HUD's fixed pieces (the menu button, prompt,
    /// and score) never cover, and it stays above the thumbs' room, the court you aim on during an owned serve or attack.
    @Test func hudClearsTheCourtYouAimOn() {
        for layout in phoneLayouts {
            let director = CameraDirector()
            director.aspect = Float(layout.size.width / layout.size.height)
            director.aimBands = layout.aimBands
            var checked = 0
            playSolo(seed: 13, seconds: 150) { s, events, ownership in
                director.ownership = ownership
                guard let window = ownership.aimWindow(in: s) else { return }
                let view = ScreenProjector(shot: director.shot(for: s, events: events), size: layout.size)
                let corners = CameraDirector.courtCorners(.away).compactMap { view.point($0) }
                guard corners.count == 4 else {
                    Issue.record("\(window): a corner is behind the camera")
                    return
                }
                checked += 1
                // Their court lies between the bands, so no fixed rect (all in the bands) touches it.
                for c in corners {
                    #expect(c.y > HUDLayout.topBand && c.y < layout.courtBottom, "\(window) \(layout.size): \(c)")
                    #expect(c.x >= 0 && c.x <= layout.size.width)
                }
                let top = corners.map(\.y).min()!, bottom = corners.map(\.y).max()!
                for r in layout.fixedRects {
                    #expect(r.maxY <= top || r.minY >= bottom, "\(r) overlaps the court \(top)...\(bottom)")
                }
            }
            #expect(checked > 100)
        }
    }

    /// Spec §4.4: with nobody playing, during `.preServe` the camera stands behind the server,
    /// from the serving team's side, whichever team serves.
    @Test func serveCamBehindServer() {
        let director = CameraDirector()
        var served: Set<TeamSide> = []
        play(local: .home, seed: 3, seconds: 150) { s, events in
            guard case .preServe = s.phase else { return }
            let side = s.score.serving
            served.insert(side)
            let server = s.lineups[side.rawValue].server()
            guard let pos = s.motion[server]?.pos else {
                Issue.record("no server on court")
                return
            }
            let shot = director.shot(for: s, events: events)
            // Further from the net than the server, on the serving team's side.
            #expect((shot.position.x - pos.x) * side.dir < -1, "camera x \(shot.position.x), server x \(pos.x)")
            // Looking over the net at the other court.
            #expect((shot.target.x - shot.position.x) * side.dir > 0)
        }
        #expect(served == Set(TeamSide.allCases))
    }

    /// Your own serve: the server from the waist up and the toss's contact point are on screen,
    /// above the thumbs' room, with their court in view (the bottom-edge cut, fixed).
    @Test func ownServeShowsServerAndToss() {
        for layout in phoneLayouts {
            for local in TeamSide.allCases {
                let director = CameraDirector()
                director.aspect = Float(layout.size.width / layout.size.height)
                director.aimBands = layout.aimBands
                var checked = 0
                playSolo(local: local, seed: 4, seconds: 150) { s, events, ownership in
                    director.ownership = ownership
                    guard ownership.aimWindow(in: s) == .serve else { return }
                    let side = s.score.serving
                    let server = s.lineups[side.rawValue].server()
                    let pos = s.motion[server]!.pos
                    let view = ScreenProjector(shot: director.shot(for: s, events: events), size: layout.size)
                    let toss = SceneMapping.tossContact(pos, team: side, game: s.settings.gameType)
                    for p in [SIMD3<Float>(pos.x, 0.9, pos.z), toss, SIMD3<Float>(pos.x, 1.9, pos.z)] {
                        guard let q = view.point(p) else {
                            Issue.record("server point behind the camera")
                            return
                        }
                        #expect(q.x > 0 && q.x < layout.size.width && q.y > HUDLayout.topBand && q.y < layout.courtBottom,
                                "\(layout.size) \(p) at \(q)")
                    }
                    checked += 1
                }
                #expect(checked > 30)
            }
        }
    }

    /// When the other team serves, the camera is behind your own back line, looking at their
    /// server across the net: the serve comes at you, from the line-ups until your pass, for a
    /// home or an away local (each phone's own side, on the same Wi-Fi).
    @Test func receiveCamFramesTheIncomingServe() {
        for local in TeamSide.allCases {
            for aspect in aspects {
                let director = CameraDirector()
                director.aspect = aspect
                var receives = 0, flights = 0, passes = 0
                playSolo(local: local, seed: 6, seconds: 150) { s, events, ownership in
                    director.ownership = ownership
                    let serving = s.score.serving
                    let pick = director.pick(s, events)
                    let theirServe: Bool
                    if case .preServe = s.phase { theirServe = serving != local } else { theirServe = false }
                    let inFlight = s.phase == .rally && serving != local && s.pending?.kind == .receive && s.touchesThisSide == 0
                        && s.lastTouch == s.lineups[serving.rawValue].server()
                    if theirServe || inFlight {
                        #expect(pick.kind == .receive, "\(local): \(pick.kind)")
                        guard pick.kind == .receive else { return }
                        receives += 1
                        if inFlight { flights += 1 }
                        let shot = pick.shot
                        // Behind your own back line, looking across the net toward their side.
                        #expect(shot.position.x * local.dir < -Court.halfLength)
                        #expect(shot.target.x * local.dir > 0)
                        // The server and the ball coming at you are on screen.
                        let server = s.lineups[serving.rawValue].server()
                        let pos = s.motion[server]!.pos
                        var points: [SIMD3<Float>] = [[pos.x, 0, pos.z], SceneMapping.tossContact(pos, team: serving, game: s.settings.gameType)]
                        if inFlight, let b = s.ball {
                            let p = b.position(at: s.time)
                            // Until it's nearly at your passers.
                            points = p.x * local.dir > -4 ? [[p.x, p.y, p.z]] : []
                        }
                        for p in points {
                            guard let q = shot.project(p, aspect: aspect) else {
                                Issue.record("behind the camera")
                                return
                            }
                            #expect(abs(q.x) <= 1 && abs(q.y) <= 1, "\(local) at \(aspect): \(p) at \(q)")
                        }
                    } else if s.phase == .rally, s.pending?.kind == .set, s.pending?.team == local, s.touchesThisSide == 1 {
                        // After your pass: the normal shots.
                        #expect(pick.kind != .receive)
                        passes += 1
                    }
                    if case .preServe = s.phase, serving == local {
                        #expect(pick.kind == .serve)
                    }
                }
                #expect(receives > 100 && flights > 10 && passes > 0, "\(local): \(receives) \(flights) \(passes)")
            }
        }
    }

    /// Off the aimed touches the camera goes wide, and a kill gets the punch-in on its landing.
    @Test func shotKinds() {
        let director = CameraDirector()
        var kinds: Set<String> = []
        play(local: .home, seed: 11, seconds: 150) { s, events in
            let pick = director.pick(s, events)
            kinds.insert("\(pick.kind)")
            if pick.kind == .killFinish, case .rally = s.phase, let f = s.ball {
                let landing = f.position(at: f.endTime)
                #expect(simd_distance(pick.shot.target, [landing.x, 0.4, landing.z]) < 1e-4)
            }
        }
        // And the two-shot of a player arguing a call with the referee.
        #expect(kinds == ["wide", "serve", "swoop", "killFinish", "dispute"])
    }

    /// The eased camera cuts to the serve and otherwise moves smoothly: no frame jumps far.
    @Test func cameraEasesBetweenShots() {
        let director = CameraDirector()
        var last: CameraShot?
        var lastKind = CameraDirector.Kind.wide
        play(local: .home, seed: 5, seconds: 60) { s, events in
            let shot = director.frame(for: s, events: events, dt: Tuning.dt)
            // It cuts to the serve and to an argument with the referee.
            let cut = (director.kind == .serve || director.kind == .dispute) && lastKind != director.kind
            if let last, !cut {
                #expect(simd_distance(last.position, shot.position) < 2.5)
                #expect(abs(last.fov - shot.fov) < 6)
            }
            last = shot
            lastKind = director.kind
        }
    }

    /// The huddle looks down over your own half: your six, feet to head, on screen below the top
    /// bar, the net in the upper half. With nobody playing it stays wide.
    @Test func huddleShotShowsYourSix() {
        for layout in phoneLayouts {
            for local in TeamSide.allCases {
                var s = GameState(settings: MatchSettings(), humans: [HumanSlot(id: soloHuman, team: local)])
                Huddle.begin(&s)
                let director = CameraDirector(ownership: HumanOwnership(human: soloHuman, side: local))
                director.aspect = Float(layout.size.width / layout.size.height)
                director.aimBands = layout.aimBands
                let (kind, shot) = director.pick(s, [])
                #expect(kind == .huddle)
                let view = ScreenProjector(shot: shot, size: layout.size)
                for (_, id) in s.lineups[local.rawValue].onCourt(isServing: s.isServing(local)) {
                    let m = s.motion[id]!
                    let h = s.rosters[local.rawValue][id].heightM
                    for y in [Float(0), h + 0.5] {
                        guard let q = view.point(m.pos, height: y) else {
                            Issue.record("\(id) behind the camera")
                            continue
                        }
                        #expect(q.x > 8 && q.x < layout.size.width - 8 && q.y > HUDLayout.topBand + 8 && q.y < layout.size.height - 8,
                                "\(layout.size) \(local) \(id) at \(q)")
                    }
                }
                let net = view.point(SIMD3<Float>(0, 0, 0))!
                #expect(net.y < layout.size.height / 2, "net at \(net)")
            }
        }
        var s = GameState(settings: MatchSettings())
        Huddle.begin(&s)
        #expect(CameraDirector().pick(s, []).kind == .wide)
    }

    @Test func projectionMatchesTheView() {
        let shot = CameraShot(position: [0, 0, 10], target: [0, 0, 0], fov: 90)
        // Straight ahead is the center; 45° up at the top edge; 45°·aspect across at the side.
        #expect(simd_distance(shot.project([0, 0, 0], aspect: 2)!, [0, 0]) < 1e-5)
        #expect(abs(shot.project([0, 10, 0], aspect: 2)!.y - 1) < 1e-4)
        #expect(abs(shot.project([20, 0, 0], aspect: 2)!.x - 1) < 1e-4)
        #expect(shot.project([0, 0, 20], aspect: 2) == nil)
        // Fitting widens the view until a far-off point is inside it, and never narrows it.
        let narrow = CameraShot(position: [0, 0, 10], target: [0, 0, 0], fov: 40)
        let wide = narrow.fitting([[15, 0, 0]], aspect: 2, edge: 1, bottom: 1)
        #expect(wide.fov > 40 && wide.fov <= 75)
        #expect(abs(wide.project([15, 0, 0], aspect: 2)!.x - 1) < 1e-3)
        #expect(narrow.fitting([[1, 0, 0]], aspect: 2).fov == 40)
        // Below the view, the bottom margin keeps room for the thumbs.
        let low = narrow.fitting([[0, -5, 0]], aspect: 2, bottom: 0.78)
        #expect(abs(low.project([0, -5, 0], aspect: 2)!.y + 0.78) < 1e-3)
    }
}

@MainActor
@Suite struct PresentationTests {
    @Test func slowRateDipsAndRecovers() {
        #expect(Presentation.slowRate(0) == 1)
        #expect(abs(Presentation.slowRate(0.5) - Presentation.slowFloor) < 1e-9)
        #expect(Presentation.slowRate(1) == 1)
        #expect(Presentation.slowRate(0.25) < 1 && Presentation.slowRate(0.25) > Presentation.slowFloor)
    }

    /// Visual only: the match steps at full rate while the drawn moment falls behind on a kill,
    /// then catches up during the dead ball. Every event still comes out, in order.
    @Test func slowMotionOnKillsIsVisualOnly() {
        let p = Presentation()
        var prev: GameState?
        var sawSlow = false, maxLag = 0.0
        var sent: [GameEvent] = [], released: [GameEvent] = []
        var kills = 0
        play(local: .home, seed: 9, seconds: 120) { s, events in
            let before = prev ?? s
            prev = s
            sent += events
            let f = p.frame(prev: before, cur: s, alpha: 0, events: events)
            released += f.events.map(\.event)
            if p.isSlow { sawSlow = true }
            maxLag = max(maxLag, p.lag)
            #expect(f.time <= s.time + 1e-9)
            #expect(f.cur.tick <= s.tick)
            for e in events {
                if case .point(_, .kill) = e { kills += 1 }
            }
            // Live again by the next serve.
            if case .preServe = s.phase, s.tick % 30 == 0 { #expect(p.lag == 0) }
        }
        #expect(kills > 0)
        #expect(sawSlow)
        #expect(maxLag > 0.15 && maxLag < Presentation.maxLag)
        // All but the last moment's events are out, in the order they happened.
        #expect(Array(sent.prefix(released.count)) == released)
        #expect(sent.count - released.count < 4)
    }
}

@MainActor
@Suite struct FeelTests {
    @Test func hapticsScaleWithPowerAndGrade() {
        let soft = Haptics.pulse(kind: .dig, power: 0.1, grade: .good)
        let hard = Haptics.pulse(kind: .dig, power: 0.9, grade: .good)
        #expect(hard.intensity > soft.intensity)
        #expect(Haptics.pulse(kind: .attack, power: 0.5, grade: .perfect).style == .rigid)
        #expect(Haptics.pulse(kind: .attack, power: 0.5, grade: .poor).style == .light)
        #expect(Haptics.pulse(kind: .attack, power: 1, grade: .perfect).intensity <= 1)
    }

    /// A haptic for each touch you own, with the character of its timing grade; none for
    /// theirs; a heavy one on kills and stuffs.
    @Test func hapticsOnlyForYourTouchesAndHeavyForKills() {
        let rig = WindowRig()
        let mine = rig.home(.z1), theirs = rig.s.lineups[1].server()
        let w = rig.open(.receive, 3, athlete: mine)
        let events = [
            FeltEvent(event: .judged(w.id, .perfect)),
            FeltEvent(event: .touched(.receive, mine, quality: 0.2)),
            FeltEvent(event: .touched(.receive, theirs, quality: 0.9)),
            FeltEvent(event: .point(.home, .kill)),
            FeltEvent(event: .point(.away, .block)),
        ]
        let pulses = Haptics.pulses(for: events, ownership: rig.ownership, in: rig.s)
        #expect(pulses.count == 3)
        // Graded by the timing (perfect), not the quality the touch came out at.
        #expect(pulses[0].style == .rigid)
        #expect(pulses[1] == Haptics.Pulse(style: .heavy, intensity: 1))
        #expect(pulses[2].style == .heavy && pulses[2].intensity < 1)
        // Nobody playing, no haptics.
        #expect(Haptics.pulses(for: events, ownership: HumanOwnership.nobody, in: rig.s).isEmpty)
        // The ding for a perfect touch of yours.
        #expect(Sounds.cues(for: [events[0]], ownership: rig.ownership) == [.perfect])
        #expect(Sounds.cues(for: [events[0]]) == [])
    }

    /// Ownership follows the open windows: a window is yours while its contact is still coming,
    /// and stays known for a moment after (for the haptics of the drawn moment).
    @Test func ownershipFollowsWindows() {
        let rig = WindowRig()
        let a = rig.home(.z4)
        #expect(rig.ownership.aimWindow(in: rig.s) == nil)
        let w = rig.open(.attack, 4, athlete: a)
        #expect(w.athlete == a)
        #expect(rig.ownership.aimWindow(in: rig.s) == .attack)
        #expect(rig.ownership.owns(a, in: rig.s))
        #expect(!rig.ownership.owns(rig.home(.z1), in: rig.s))
        rig.closeAll()
        #expect(rig.ownership.next == nil)
        #expect(rig.ownership.window(w.id)?.closedTick == rig.s.tick)
        #expect(rig.ownership.owns(a, in: rig.s))
        rig.wait(Int(HumanOwnership.recentSeconds * 60) + 2)
        #expect(!rig.ownership.owns(a, in: rig.s))
        // The serve's window comes again with the toss's top: the toss is up.
        let serve = rig.open(.serve, 5, athlete: rig.s.lineups[0].server(), inTicks: 300)
        #expect(!serve.tossed)
        #expect(rig.ownership.aimWindow(in: rig.s) == .serve)
        rig.ownership.observe([.window(serve.id, .serve, owner: soloHuman, contactTick: rig.s.tick + 33)], in: rig.s)
        #expect(rig.ownership.window(serve.id)?.tossed == true)
        #expect(rig.ownership.window(serve.id)?.contactTick == rig.s.tick + 33)
        // Someone else's window isn't ours.
        rig.ownership.observe([.window(ContactID(raw: 77), .dig, owner: HumanID(raw: 2), contactTick: 0)], in: rig.s)
        #expect(rig.ownership.window(ContactID(raw: 77)) == nil)
    }

    @Test func soundCues() {
        let s = GameState(settings: MatchSettings())
        let id = s.lineups[0].server()
        let cues = Sounds.cues(for: [
            FeltEvent(event: .touched(.set, id, quality: 1)),
            FeltEvent(event: .erred(.attack, id, .net)),
            FeltEvent(event: .point(.away, .attackError)),
            FeltEvent(event: .point(.home, .kill)),
        ])
        #expect(cues == [.set, .net, .floor, .whistle(.rallyEnd), .crowd(level: 0.45), .floor, .whistle(.rallyEnd), .crowd(level: 1)])
        // The synthesized buffers build without trouble.
        _ = Sounds()
    }

    @Test func startChoicesMakeTheSettings() {
        let c = StartChoices(gameType: .womens, tempo: .stupidFast, difficulty: .hard, system: .sixTwo, startingRotation: 4)
        let s = c.matchSettings(seed: 42)
        #expect(s.gameType == .womens)
        #expect(s.tempo == .stupidFast)
        #expect(s.difficulty == .hard)
        #expect(s.seed == 42)
        #expect(s.humanSides == [.home])
        #expect(s.team(.home) == TeamSettings(system: .sixTwo, startingRotation: 4))
        #expect(s.team(.away) == TeamSettings())
        #expect(s.validate().isEmpty)
        // The defaults are the spec's: men's, Faster, medium, a 5-1 from rotation 1.
        let d = StartChoices().matchSettings(seed: 1)
        #expect(d.gameType == .mens && d.tempo == .faster && d.difficulty == .medium)
        #expect(d.team(.home) == TeamSettings())
        // A match runs from them.
        var g = GameState(settings: s)
        for _ in 0..<600 { _ = step(&g, inputs: []) }
        #expect(g.tick == 600)
    }
}
