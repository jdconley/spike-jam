import Testing
@testable import SpikeCore

/// `side` about to set, receiving, off a pass of `quality`: in `rotation`, or one whose setter is
/// in the back row, so all three front-row hitters and the pipe are live and there's no dump.
private func settingState(_ side: TeamSide = .home, rotation: Int? = nil, quality: Float = 1) -> GameState {
    for r in rotation.map({ [$0] }) ?? Array(1...6) {
        var settings = MatchSettings()
        settings.teams = [TeamSettings(startingRotation: r), TeamSettings(startingRotation: r)]
        settings.firstServer = side.other
        var s = GameState(settings: settings, humans: [HumanSlot(id: h1, team: side)])
        s.phase = .rally
        let setter = s.lineups[side.rawValue].settingSetter(isServing: s.isServing(side))
        s.notes.passQuality = quality
        s.pending = PendingContact(kind: .set, team: side, athlete: setter, tick: s.tick + 60, quality: quality, id: ContactID(raw: 40),
                                   owner: h1)
        let calls = Set(liveCalls(s, team: side, passQuality: 1).map(\.1))
        if rotation != nil || calls.isSuperset(of: [.pipe]) && !calls.contains(.dump) && calls.count >= 4 { return s }
    }
    fatalError("no such rotation")
}

private func call(_ c: PlayCall, _ p: Position, _ s: inout GameState, _ side: TeamSide = .home) -> AthleteID {
    let id = s.rosters[side.rawValue].ids(p).first { s.lineups[side.rawValue].zone(of: $0)?.isFrontRow == true }!
    s.calls[side.rawValue].byAthlete[id] = c
    return id
}

private func front(_ p: Position, _ s: GameState, _ side: TeamSide = .home) -> AthleteID {
    s.rosters[side.rawValue].ids(p).first { s.lineups[side.rawValue].zone(of: $0)?.isFrontRow == true }!
}

@Test(arguments: TeamSide.allCases) func directionsAreSeenFromBehindYourTeam(side: TeamSide) {
    let s = GameState(settings: MatchSettings())
    // From behind your team, facing the net: forward is dir on x, and left is forward × up.
    let forward = Vec2(x: side.dir, z: 0), left = Vec2(x: 0, z: -side.dir)
    func spot(_ kind: TouchKind, _ shot: Shot, _ d: PadDirection) -> Vec2 { AimPad.aim(kind, shot: shot, d, side: side, s)!.spot }
    func past(_ v: Vec2) -> Float { v.x * forward.x + v.z * forward.z }
    func leftOf(_ v: Vec2) -> Float { v.x * left.x + v.z * left.z }
    for kind in [TouchKind.serve, .attack] {
        // Up is deep middle of their court; up-left is deep and to the left.
        let up = spot(kind, .power, .up)
        #expect(past(up) > 6.5 && past(up) < 9 && leftOf(up) == 0)
        #expect(past(spot(kind, .power, .upLeft)) > 6.5 && leftOf(spot(kind, .power, .upLeft)) > 2)
        #expect(past(spot(kind, .power, .upRight)) > 6.5 && leftOf(spot(kind, .power, .upRight)) < -2)
        // Sideways, and back and sideways, is the sharp short-court angle; down the middle seam.
        for (d, sign) in [(PadDirection.left, Float(1)), (.downLeft, 1), (.right, -1), (.downRight, -1)] {
            // A swing's is inside the 3 m line, for a bounce, but no tip.
            let depth = past(spot(kind, .power, d))
            #expect(kind == .serve ? depth < 4.5 : depth > 2.4 && depth < Tuning.steepDepth)
            #expect(leftOf(spot(kind, .power, d)) * sign > 2)
        }
        #expect(spot(kind, .power, .left) == spot(kind, .power, .downLeft))
        #expect(abs(leftOf(spot(kind, .power, .down))) < 1 && past(spot(kind, .power, .down)) < 6)
        #expect(AimPad.aim(kind, shot: .power, .up, side: side, s)?.shot == .power)
    }
    // Every serve shot aims at the same court zones and keeps its shot type.
    for shot in [Shot.curveLeft, .curveRight, .float] {
        for d in PadDirection.allCases {
            #expect(spot(.serve, shot, d) == spot(.serve, .power, d))
            #expect(AimPad.aim(.serve, shot: shot, d, side: side, s)?.shot == shot)
        }
    }
    // Right-thumb shot maps.
    #expect(AimPad.serveShot(nil) == .power && AimPad.serveShot(.up) == .power)
    #expect(AimPad.serveShot(.left) == .curveLeft && AimPad.serveShot(.right) == .curveRight && AimPad.serveShot(.down) == .float)
    #expect(AimPad.attackShot(nil) == .power && AimPad.attackShot(.up) == .powerTip && AimPad.attackShot(.down) == .tip)
    #expect(AimPad.attackShot(.left) == .downBall && AimPad.attackShot(.right) == .downBall)
    // Attack variations: powerTip reaches mid-deep court, tip stays short behind the block, downBall covers full court.
    for d in [PadDirection.upLeft, .up, .upRight] {
        #expect((4.5...6.5).contains(past(spot(.attack, .powerTip, d))))
        #expect(past(spot(.attack, .tip, d)) < Tuning.tipDepth)
        #expect(spot(.attack, .downBall, d) == spot(.attack, .power, d))
    }
    // Dumps: short across the front, and the deep corners.
    for (d, sign) in [(PadDirection.left, Float(1)), (.up, 0), (.right, -1)] {
        #expect(past(spot(.set, .tip, d)) < 2.6)
        #expect(sign == 0 ? leftOf(spot(.set, .tip, d)) == 0 : leftOf(spot(.set, .tip, d)) * sign > 1.5)
    }
    #expect(past(spot(.set, .tip, .upLeft)) > 6.5 && leftOf(spot(.set, .tip, .upLeft)) > 2)
    #expect(past(spot(.set, .tip, .upRight)) > 6.5 && leftOf(spot(.set, .tip, .upRight)) < -2)
    // No push is AutoAim's, and a set, pass or block isn't aimed at the floor.
    #expect(AimPad.aim(.attack, shot: .power, nil, side: side, s) == nil && AimPad.aim(.attack, shot: .tip, nil, side: side, s) == nil)
    for kind in [TouchKind.receive, .dig, .block] { #expect(AimPad.aim(kind, shot: .power, .up, side: side, s) == nil) }
    #expect(AimPad.aim(.set, shot: .power, .up, side: side, s) == nil)
    #expect(AimPad.zones(.set, shot: .power, side: side, s).isEmpty && AimPad.zones(.block, shot: .tip, side: side, s).isEmpty)
}

@Test func zonesCoverTheirCourt() {
    for side in TeamSide.allCases {
        for s in [GameState(settings: MatchSettings()), settingState(side)] {
            for (kind, shot) in [(TouchKind.serve, Shot.power), (.serve, .float), (.serve, .curveLeft),
                                 (.attack, .power), (.attack, .powerTip), (.attack, .tip), (.attack, .downBall),
                                 (.set, .tip)] {
                let zones = AimPad.zones(kind, shot: shot, side: side, s)
                #expect(zones.count == 6)
                for (d, aim) in zones {
                    #expect(AimPad.aim(kind, shot: shot, d, side: side, s) == aim)
                    let p = LocalFrame.toLocal(aim.spot, team: side.other)
                    #expect(p.d > 0.3 && p.d < Court.halfLength && abs(p.l) < Court.halfWidth, "\(kind) \(shot) \(d) \(p)")
                }
                // Every push lights one of them.
                for d in PadDirection.allCases {
                    #expect(zones.contains { $0.1 == AimPad.aim(kind, shot: shot, d, side: side, s) })
                }
            }
            // The power zones leave nowhere past their 3 m line more than 2.6 m away.
            let spots = AimPad.zones(.attack, shot: .power, side: side, s).map { LocalFrame.toLocal($0.1.spot, team: side.other) }
            var farthest: Float = 0
            for i in 0...60 {
                for j in 0...90 {
                    let p = LocalSpot(d: 3 + Float(i) * 0.1, l: -4.5 + Float(j) * 0.1)
                    farthest = max(farthest, spots.map { $0.distance(to: p) }.min()!)
                }
            }
            #expect(farthest < 2.6, "\(farthest)")
        }
    }
}

@Test(arguments: TeamSide.allCases) func setMapOfAFullFrontRow(side: TeamSide) {
    var s = settingState(side)
    let oh = call(.four, .outside, &s, side), mb = call(.one, .middle, &s, side), opp = call(.five, .opposite, &s, side)
    let pipe = liveCalls(s, team: side, passQuality: 1).first { $0.1 == .pipe }!.0
    #expect(AimPad.hitters(s, team: side) == [.left: oh, .up: mb, .right: opp, .down: pipe])
    // Diagonals reach the pins, and the back row's diagonals the nearest there is.
    let map = AimPad.hitters(s, team: side)
    #expect(AimPad.pick(.upLeft, map) == oh && AimPad.pick(.upRight, map) == opp)
    #expect(AimPad.pick(.left, map) == oh && AimPad.pick(.up, map) == mb && AimPad.pick(.down, map) == pipe)
    // The block sees them mirrored: their outside is on its right.
    let reads = AimPad.reads(s, against: side)
    #expect(reads == [.right: oh, .up: mb, .left: opp, .down: pipe])
}

@Test func aBailOutSetterIsNotOnTheMap() {
    // Each live hitter in turn sets for the setter, in every rotation: the map and the reads are
    // the hitters the set can go to, never themselves.
    var checked = 0
    for side in TeamSide.allCases {
        for r in 1...6 {
            for (hitter, call) in liveCalls(settingState(side, rotation: r), team: side, passQuality: 1) where call != .dump {
                var s = settingState(side, rotation: r)
                s.notes.passQuality = Tuning.bailOutPassQuality
                guard liveCalls(s, team: side, passQuality: s.notes.passQuality).contains(where: { $0.0 == hitter }) else { continue }
                s.pending!.athlete = hitter
                let can = Set(SetterAI.options(s, team: side, passQuality: s.notes.passQuality, setter: hitter)
                    .filter { $0.call != .dump }.map(\.hitter))
                let map = AimPad.hitters(s, team: side)
                #expect(!can.contains(hitter) && Set(map.values) == can)
                #expect(Set(AimPad.reads(s, against: side).values) == can)
                for d in PadDirection.allCases { #expect(AimPad.pick(d, map) != hitter) }
                checked += 1
            }
        }
    }
    #expect(checked > 20)
}

@Test func backRowMap() {
    // The A and the D are the down diagonals, and the block sees them crossed over.
    var sawA = false, sawD = false
    for r in 1...6 {
        var s = settingState(rotation: r)
        for id in s.rosters[0].ids(.outside) where s.lineups[0].zone(of: id)?.isFrontRow == false { s.calls[0].byAthlete[id] = .a }
        let map = AimPad.hitters(s, team: .home), reads = AimPad.reads(s, against: .home)
        for (id, c) in liveCalls(s, team: .home, passQuality: 1) {
            if c == .a { sawA = true; #expect(map[.downLeft] == id && reads[.downRight] == id) }
            if c == .d { sawD = true; #expect(map[.downRight] == id && reads[.downLeft] == id) }
        }
        // Never the dump, and every other live hitter once.
        let hitters = liveCalls(s, team: .home, passQuality: 1).filter { $0.1 != .dump }.map(\.0)
        #expect(Set(map.values) == Set(hitters) && map.count == hitters.count)
    }
    #expect(sawA && sawD)
}

@Test func sharedDirectionsMoveOver() {
    // A slide ends inside the opposite's Red: the opposite keeps right, the middle moves beside.
    var s = settingState()
    let opp = call(.red, .opposite, &s), mb = call(.slide, .middle, &s)
    var map = AimPad.hitters(s, team: .home)
    #expect(map[.right] == opp && map[.upRight] == mb && map[.up] == nil)
    // Up has nobody: the slide is nearest.
    #expect(AimPad.pick(.up, map) == mb)
    // An X: the middle's 1 is nearest the middle, the outside's 32 moves to its left.
    s = settingState()
    let oh = call(.thirtyTwo, .outside, &s), one = call(.one, .middle, &s)
    map = AimPad.hitters(s, team: .home)
    #expect(map[.up] == one && map[.upLeft] == oh && map[.left] == nil)
    #expect(AimPad.pick(.left, map) == oh)
    // Every combination of calls gives every hitter a direction of their own.
    for a in [PlayCall.four, .go, .hut, .thirtyTwo] {
        for b in [PlayCall.one, .thirtyOne, .backOne, .slide] {
            for c in [PlayCall.five, .red, .thirtyTwo] {
                var s = settingState()
                _ = call(a, .outside, &s)
                _ = call(b, .middle, &s)
                _ = call(c, .opposite, &s)
                let live = liveCalls(s, team: .home, passQuality: 1)
                #expect(Set(AimPad.hitters(s, team: .home).values) == Set(live.map(\.0)), "\(a) \(b) \(c)")
            }
        }
    }
}

@Test func pickFallsToTheNearest() {
    let a = AthleteID(team: .home, index: 1), b = AthleteID(team: .home, index: 2)
    let map: [PadDirection: AthleteID] = [.left: a, .down: b]
    #expect(AimPad.pick(.upLeft, map) == a && AimPad.pick(.up, map) == a)
    #expect(AimPad.pick(.right, map) == b && AimPad.pick(.downRight, map) == b)
    // A diagonal between two goes to its side.
    #expect(AimPad.pick(.downLeft, map) == a)
    for d in PadDirection.allCases {
        #expect(AimPad.pick(d, [.upRight: b]) == b)
        #expect(AimPad.pick(d, [:]) == nil)
    }
    // Off a bad pass only the high balls are left, and every push still finds one.
    let s = settingState(quality: 0.2)
    let bad = AimPad.hitters(s, team: .home)
    #expect(bad[.up] == nil)
    for d in PadDirection.allCases { #expect(bad.values.contains(AimPad.pick(d, bad)!)) }
}

@Test func whenYouCanDump() {
    // A front-row setter off a good pass.
    let up = (1...6).first { r in
        let s = settingState(rotation: r)
        return s.lineups[0].zone(of: s.pending!.athlete!)?.isFrontRow == true
    }!
    let id = ContactID(raw: 40)
    var s = settingState(rotation: up)
    #expect(AimPad.canDump(s, contact: id))
    #expect(AimPad.hitters(s, team: .home).values.contains(s.pending!.athlete!) == false)
    // Only the contact that is up, and only a set.
    #expect(!AimPad.canDump(s, contact: ContactID(raw: 41)))
    var attack = s
    attack.pending!.kind = .attack
    #expect(!AimPad.canDump(attack, contact: id))
    // Off a pass just good enough, and one that isn't.
    s.notes.passQuality = PlayBook.outOfSystemPass
    #expect(AimPad.canDump(s, contact: id))
    s.notes.passQuality = PlayBook.outOfSystemPass - 0.01
    #expect(!AimPad.canDump(s, contact: id))
    // A teammate bailing out the setter, even a front-row one.
    s = settingState(rotation: up)
    s.pending!.athlete = front(.middle, s)
    #expect(!AimPad.canDump(s, contact: id))
    // The setter in the back row.
    s = settingState(rotation: up)
    for _ in 0..<3 { s.lineups[0].rotate() }
    #expect(s.lineups[0].zone(of: s.pending!.athlete!)?.isFrontRow == false)
    #expect(!AimPad.canDump(s, contact: id))
    // A 6-2's front-row setter plays opposite: the one setting is in the back.
    var six = MatchSettings()
    six.teams = [TeamSettings(system: .sixTwo), TeamSettings()]
    var t = GameState(settings: six)
    t.notes.passQuality = 1
    t.pending = PendingContact(kind: .set, team: .home, athlete: t.lineups[0].settingSetter(isServing: t.isServing(.home)), tick: 90, id: id)
    #expect(!AimPad.canDump(t, contact: id))
}

// MARK: - AutoAim

@Test func autoAimIsFixedPerContact() {
    var states: [GameState] = []
    for game in GameType.allCases { states += setsInTheAir(game, count: 6) }
    var spots = Set<Vec2Key>()
    for start in states {
        // The same answer on every step of the flight, whatever anyone does, and no dice rolled.
        var s = start
        let id = s.pending!.id
        let power = AutoAim.aim(id, .attack, shot: .power, s), tip = AutoAim.aim(id, .attack, shot: .tip, s)
        #expect(power?.shot == .power && tip?.shot == .tip)
        spots.insert(Vec2Key(power!.spot))
        // One of the zones that can be lit.
        #expect(AimPad.zones(.attack, shot: .power, side: .home, s).contains { $0.1 == power })
        while s.pending?.id == id, s.tick < start.pending!.tick {
            let rng = s.rng
            #expect(AutoAim.aim(id, .attack, shot: .power, s) == power && AutoAim.aim(id, .attack, shot: .tip, s) == tip)
            #expect(s.rng == rng)
            _ = step(&s, inputs: [])
        }
        // Nothing for a contact that isn't coming, or one that isn't aimed.
        #expect(AutoAim.aim(ContactID(raw: 9999), .attack, shot: .power, start) == nil)
        #expect(AutoAim.aim(id, .serve, shot: .power, start) == nil && AutoAim.hitter(id, start) == nil)
        for kind in [TouchKind.receive, .dig, .block] { #expect(AutoAim.aim(id, kind, shot: .power, start) == nil) }
    }
    #expect(spots.count >= 3)
}

private struct Vec2Key: Hashable {
    let x: Float, z: Float
    init(_ v: Vec2) { x = v.x; z = v.z }
}

@Test func autoAimDiffersAcrossContacts() {
    var s = settingState()
    s.pending!.kind = .attack
    var power = Set<Vec2Key>(), soft = Set<Vec2Key>(), dumps = Set<Vec2Key>(), serves = Set<Vec2Key>()
    for raw in UInt32(1)...60 {
        let id = ContactID(raw: raw)
        s.pending!.id = id
        s.pending!.kind = .attack
        power.insert(Vec2Key(AutoAim.aim(id, .attack, shot: .power, s)!.spot))
        soft.insert(Vec2Key(AutoAim.aim(id, .attack, shot: .tip, s)!.spot))
        s.pending!.kind = .set
        let dump = AutoAim.aim(id, .set, shot: .tip, s)!
        #expect(AimPad.aim(.set, shot: .tip, .down, side: .home, s) == dump)
        #expect(AutoAim.aim(id, .set, shot: .power, s) == nil)
        dumps.insert(Vec2Key(dump.spot))
        s.pending!.kind = .serve
        let jump = AutoAim.aim(id, .serve, shot: .power, s)!, float = AutoAim.aim(id, .serve, shot: .float, s)!
        #expect(jump.shot == .power && float.shot == .float && jump.spot == float.spot)
        serves.insert(Vec2Key(jump.spot))
        // Short, on their court.
        for aim in [dump] {
            let p = LocalFrame.toLocal(aim.spot, team: .away)
            #expect(p.d > 0.5 && p.d < 3 && abs(p.l) < 4.2)
        }
    }
    #expect(power.count >= 4 && serves.count == 6 && soft.count >= 4 && dumps.count > 50)
    // Another match's contact with the same number gets its own.
    var other = s
    other.settings.seed &+= 1
    let a = (UInt32(1)...60).map { raw -> Vec2 in
        s.pending!.id = ContactID(raw: raw); return AutoAim.aim(s.pending!.id, .serve, shot: .power, s)!.spot
    }
    let b = (UInt32(1)...60).map { raw -> Vec2 in
        other.pending!.id = ContactID(raw: raw); return AutoAim.aim(other.pending!.id, .serve, shot: .power, other)!.spot
    }
    #expect(a != b)
}

@Test func autoHitterNeverDumps() {
    var picks = Set<AthleteID>()
    for r in 1...6 {
        for quality: Float in [1, 0.5, 0.2] {
            var s = settingState(rotation: r, quality: quality)
            let live = Set(liveCalls(s, team: .home, passQuality: quality).filter { $0.1 != .dump }.map(\.0))
            for raw in UInt32(1)...40 {
                s.pending!.id = ContactID(raw: raw)
                let rng = s.rng
                let hitter = AutoAim.hitter(s.pending!.id, s)!
                #expect(hitter != s.pending!.athlete && live.contains(hitter))
                #expect(s.rng == rng)
                // Blockers moving doesn't change it.
                var moved = s
                for id in moved.motion.keys where id.team == .away { moved.motion[id]!.pos.z *= -1 }
                #expect(AutoAim.hitter(s.pending!.id, moved) == hitter)
                if quality == 1 { picks.insert(hitter) }
            }
        }
    }
    #expect(picks.count >= 4)
}
