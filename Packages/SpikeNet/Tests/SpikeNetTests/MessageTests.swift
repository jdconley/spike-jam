import Foundation
import SpikeCore
import Testing
@testable import SpikeNet

/// A state with everything going: two humans, a rally in progress with the ball in the air.
func busyState(seed: UInt64 = 7, bigPlays: BigPlayMode = .off) -> GameState {
    var settings = MatchSettings()
    settings.seed = seed
    settings.bigPlays = bigPlays
    var humans = [SimHuman(id: HumanID(raw: 1), team: .home, skill: 0.8, seed: seed),
                  SimHuman(id: HumanID(raw: 2), team: .away, skill: 0.8, seed: seed + 1)]
    var s = GameState(settings: settings, humans: humans.map(\.slot))
    for _ in 0..<(60 * 20) {
        let inputs = humans.indices.flatMap { humans[$0].inputs(for: s) }
        _ = step(&s, inputs: inputs)
        if s.step > 60 * 12, s.ball != nil, s.phase == .rally, !s.inputBuffer.isEmpty || s.notes.block != nil { break }
    }
    return s
}

@Suite struct MessageTests {
    @Test func roundTripAll() throws {
        let s = busyState()
        let h = HumanID(raw: 3)
        let snap = Snapshot(
            step: s.step, dynamic: s.dynamic(),
            confirmedThrough: [Confirmation(human: h, input: 9, reliable: 2, packetStep: s.step + 2)],
            confirmed: Confirmed(step: s.step - 9, points: [3, 4], winner: nil,
                                 celebrations: [Celebration(seq: 1, step: 40, kind: .point(.home, .kill)),
                                                Celebration(seq: 2, step: 41, kind: .sideOut(.home, rotation: 2)),
                                                Celebration(seq: 3, step: 41, kind: .fire(AthleteID(team: .home, index: 2), on: true)),
                                                Celebration(seq: 4, step: 99, kind: .matchWon(.away))]))
        let c = ContactID(raw: 77)
        let a = AthleteID(team: .away, index: 3)
        let actions: [InputAction] = [
            .press(contact: c), .release(contact: c, aim: Vec2(x: -4, z: 1.5), shot: .power),
            .release(contact: c, aim: nil, shot: .tip), .release(contact: c, aim: Vec2(x: 5, z: -2), shot: .roll),
            .release(contact: c, aim: nil, shot: .tool), .dump(contact: c, aim: Vec2(x: 2, z: 3)), .dump(contact: c, aim: nil),
            .tap(contact: c), .setTo(contact: c, hitter: a), .block(contact: c), .read(hitter: a),
            .pick(.ball), .pick(.athlete(a)), .call(a, .slide), .combo(.x), .switchTo(.athlete(a)), .ready,
            .teamSettings(TeamSettings(system: .sixTwo, startingRotation: 4, difficulty: .hard)),
        ]
        var messages: [Message] = [
            .hello(nickname: "Pancake Pete", version: Wire.version),
            .welcome(human: h, settings: s.settings, startStep: 1234),
            .inputs(step: 99, ack: 97, first: 12,
                    items: actions.enumerated().map { NetInput(PlayerInput(human: h, tick: 90 + $0.offset, offset: 0.004, action: $0.element), seen: $0.offset % 2 == 0 ? 95 : nil) }),
            .inputs(step: -1, ack: -1, first: 0, items: []),
            .snapshot(snap),
            .timeHint(adjustPPM: -1000),
            .timeHint(adjustPPM: Int16.max),
            .ack(seq: 41),
            .bye,
            .paused(step: 4321),
        ]
        messages += actions.map { .reliable(seq: 5, $0) }
        for m in messages {
            do {
                let d = try Wire.encode(m)
                #expect(try Wire.decode(d) == m, "\(m)")
                #expect(d.count <= Wire.maxPacket)
            } catch {
                Issue.record("\(String(describing: m).prefix(80)): \(error)")
            }
        }
        // A snapshot carries the whole changing state, unchanged.
        guard case .snapshot(let back) = try Wire.decode(try Wire.encode(.snapshot(snap))) else {
            Issue.record("not a snapshot")
            return
        }
        #expect(GameState(settings: s.settings, rosters: s.rosters, dynamic: back.dynamic) == s)
    }

    /// Phones on an earlier build don't play with this one's curved flights and shots.
    @Test func versionCountsBigPlays() throws {
        #expect(Wire.version == 6)
        var s = busyState()
        s.ball = Flight.make(from: Vec3(x: -9, y: 2.8, z: 0), to: Vec3(x: 6, y: 0, z: 1), duration: 0.9, startTime: s.time,
                             curve: Vec3(x: 0, y: 0.38, z: 1.05), wobble: 0.45)
        let snap = Snapshot(step: s.step, dynamic: s.dynamic(), confirmedThrough: [],
                            confirmed: Confirmed(step: 0, points: [0, 0], winner: nil, celebrations: []))
        guard case .snapshot(let back) = try Wire.decode(try Wire.encode(.snapshot(snap))) else {
            Issue.record("not a snapshot")
            return
        }
        #expect(back.dynamic.ball == s.ball)
    }

    /// A tool on its way to the block is part of the snapshot.
    @Test func toolInASnapshot() throws {
        var s = busyState()
        s.notes.tool = .perfect
        let snap = Snapshot(step: s.step, dynamic: s.dynamic(), confirmedThrough: [],
                            confirmed: Confirmed(step: 0, points: [0, 0], winner: nil, celebrations: []))
        guard case .snapshot(let back) = try Wire.decode(try Wire.encode(.snapshot(snap))) else {
            Issue.record("not a snapshot")
            return
        }
        #expect(back.dynamic.notes.tool == .perfect)
    }

    /// A jump timed in slow time is carried whole, and one no match makes is refused.
    @Test func jumpsInASnapshot() throws {
        let s = busyState()
        let id = s.motion.keys.sorted { ($0.team.rawValue, $0.index) < ($1.team.rawValue, $1.index) }[3]
        func sent(_ j: Jump) throws -> Jump? {
            var s = s
            s.motion[id]!.jump = j
            guard case .snapshot(let back) = try Wire.decode(try Wire.encode(.snapshot(Snapshot(
                step: s.step, dynamic: s.dynamic(), confirmedThrough: [],
                confirmed: Confirmed(step: 0, points: [0, 0], winner: nil, celebrations: []))))) else { return nil }
            return back.dynamic.motion.first { $0.id == id }?.motion.jump
        }
        let jump = Jump(startTick: s.tick, durationTicks: 28, height: 0.7, lead: 8, rise: 11)
        #expect(try sent(jump) == jump)
        for bad in [Int.max, Int.min] {
            #expect(throws: (any Error).self) { try sent(Jump(startTick: bad, durationTicks: 28, height: 0.7)) }
            #expect(throws: (any Error).self) { try sent(Jump(startTick: 9, durationTicks: bad, height: 0.7)) }
            #expect(throws: (any Error).self) { try sent(Jump(startTick: 9, durationTicks: 28, height: 0.7, lead: bad)) }
            #expect(throws: (any Error).self) { try sent(Jump(startTick: 9, durationTicks: 28, height: 0.7, rise: bad)) }
        }
    }

    /// A touch is judged against the contact its toucher saw, and a dump is one.
    @Test func dumpIsPlacedWithItsContact() throws {
        var s = busyState()
        s.pending?.id = ContactID(raw: 900)
        s.slow = SlowTime()
        s.pending?.tick = 500
        let dump = PlayerInput(human: HumanID(raw: 1), tick: 480, action: .dump(contact: ContactID(raw: 900), aim: nil))
        #expect(Placement.placed(NetInput(dump, seen: 498), s)?.tick == 482)
    }

    @Test func rejectsGarbage() {
        #expect(throws: (any Error).self) { try Wire.decode(Data([1, 2, 3])) }
        #expect(throws: (any Error).self) { try Wire.decode(Data([Wire.format, 200, 7])) }
        #expect(throws: (any Error).self) { try Wire.decode(Data()) }
        // A shot that isn't one: the last byte of a release.
        let release = Message.reliable(seq: 5, .release(contact: ContactID(raw: 7), aim: nil, shot: .tool))
        var bad = try! Wire.encode(release)
        #expect(bad.last == Shot.tool.rawValue)
        bad[bad.count - 1] = 9
        #expect(throws: (any Error).self) { try Wire.decode(bad) }
        // A truncated snapshot.
        let d = try! Wire.encode(.snapshot(Snapshot(step: 1, dynamic: busyState().dynamic(), confirmedThrough: [],
                                                    confirmed: Confirmed(step: 0, points: [0, 0], winner: nil, celebrations: []))))
        #expect(throws: (any Error).self) { try Wire.decode(d.prefix(d.count - 3)) }
    }

    /// The busiest snapshot of 50 matches, two simulated humans each, fits a packet, big plays and all.
    @Test(arguments: [BigPlayMode.off, .all]) func snapshotFits(bigPlays: BigPlayMode) throws {
        var biggest = 0
        var at = ""
        for m in 0..<50 {
            var settings = MatchSettings()
            settings.seed = UInt64(100 + m)
            settings.bigPlays = bigPlays
            var humans = [SimHuman(id: HumanID(raw: 1), team: .home, skill: 0.7, seed: settings.seed),
                          SimHuman(id: HumanID(raw: 2), team: .away, skill: 0.7, seed: settings.seed + 1)]
            var s = GameState(settings: settings, humans: humans.map(\.slot))
            while s.phase != .matchOver && s.step < 60 * 60 * 20 {
                let inputs = humans.indices.flatMap { humans[$0].inputs(for: s) }
                _ = step(&s, inputs: inputs)
                // Sampled when everything is in play: the ball in the air and all twelve moving.
                guard s.step % 7 == 0, s.ball != nil, s.motion.values.filter({ $0.vel != .zero }).count == 12 else { continue }
                let snap = Snapshot(step: s.step, dynamic: s.dynamic(),
                                    confirmedThrough: humans.map { Confirmation(human: $0.id, input: 99_999, reliable: 999, packetStep: s.step + 3) },
                                    confirmed: Confirmed(step: s.step - 9, points: s.score.points, winner: nil,
                                                         celebrations: (0..<ServerLoop.celebrationsPerSnapshot).map {
                                                             Celebration(seq: UInt32(1000 + $0), step: s.step - 30, kind: .fire(AthleteID(team: .home, index: 5), on: true))
                                                         }))
                let n = try Wire.encode(.snapshot(snap)).count
                if n > biggest {
                    biggest = n
                    at = "match \(m) step \(s.step)"
                }
            }
        }
        print("biggest snapshot, big plays \(bigPlays): \(biggest) bytes (\(at))")
        #expect(biggest > 0 && biggest <= Wire.maxPacket)
    }

    /// Slow time no match has is refused with the snapshot it came in, before anything reads it.
    @Test func badSlowTimeIsRefused() throws {
        struct Raw: Codable {
            var spans: [SlowTime.Span]
            var past: Int
        }
        let s = busyState(seed: 3)
        #expect(!s.slow.spans.isEmpty)
        var raw = Raw(spans: s.slow.spans, past: s.slow.past)
        let good = try BinaryEncoder().encode(s.slow)
        #expect(Array(good) == Array(try BinaryEncoder().encode(raw)))
        let packet = [UInt8](try Wire.encode(.snapshot(Snapshot(
            step: s.step, dynamic: s.dynamic(), confirmedThrough: [],
            confirmed: Confirmed(step: 0, points: [0, 0], winner: nil, celebrations: [])))))
        let at = try #require((0...(packet.count - good.count)).first { Array(packet[$0..<($0 + good.count)]) == Array(good) })
        func swapped(_ bytes: [UInt8]) -> Data { Data(packet[..<at] + bytes + packet[(at + good.count)...]) }
        _ = try Wire.decode(swapped(Array(good)))
        raw.spans[0].extra = .max
        #expect(throws: (any Error).self) { try Wire.decode(swapped(Array(try BinaryEncoder().encode(raw)))) }
        raw = Raw(spans: [], past: .max)
        #expect(throws: (any Error).self) { try Wire.decode(swapped(Array(try BinaryEncoder().encode(raw)))) }
    }

    /// Big plays no match has are refused with the snapshot they came in.
    @Test func badBigPlaysAreRefused() throws {
        let s = busyState(seed: 3, bigPlays: .all)
        func packet(_ change: (inout DynamicState) -> Void) throws -> Data {
            var d = s.dynamic()
            change(&d)
            return try Wire.encode(.snapshot(Snapshot(step: s.step, dynamic: d, confirmedThrough: [],
                                                      confirmed: Confirmed(step: 0, points: [0, 0], winner: nil, celebrations: []))))
        }
        func made(_ change: (inout BigPlay) -> Void) throws -> Data {
            try packet {
                var p = BigPlay(kind: .butter, athlete: AthleteID(team: .home, index: 0), spot: .zero, bits: 7, startStep: 40, steps: 42, returnSteps: 30)
                change(&p)
                $0.bigPlays.newest = p
            }
        }
        guard case .snapshot(let back) = try Wire.decode(try made { _ in }) else {
            Issue.record("not a snapshot")
            return
        }
        #expect(back.dynamic.bigPlays.newest?.kind == .butter)
        #expect(throws: (any Error).self) { try Wire.decode(try made { $0.startStep = .max }) }
        #expect(throws: (any Error).self) { try Wire.decode(try made { $0.steps = .max }) }
        #expect(throws: (any Error).self) { try Wire.decode(try made { $0.slams = true }) }
        #expect(throws: (any Error).self) { try Wire.decode(try made { $0.returnSteps = -1 }) }
        #expect(throws: (any Error).self) { try Wire.decode(try made { $0.spot = Vec2(x: .nan, z: 0) }) }
        #expect(throws: (any Error).self) { try Wire.decode(try made { $0.spot = Vec2(x: 0, z: -.infinity) }) }
        #expect(throws: (any Error).self) { try Wire.decode(try made { $0.athlete = AthleteID(team: .away, index: 7) }) }
    }

    /// A snapshot whose ticks no match has at its step is nothing to go by.
    @Test func ticksOutOfBoundsAreRefused() throws {
        let s = busyState(seed: 3, bigPlays: .all)
        func sane(_ change: (inout Snapshot) -> Void) -> Bool {
            var snap = Snapshot(step: s.step, dynamic: s.dynamic(), confirmedThrough: [],
                                confirmed: Confirmed(step: 0, points: [0, 0], winner: nil, celebrations: []))
            change(&snap)
            return snap.isSane
        }
        #expect(sane { _ in })
        #expect(!sane { $0.step += 1 })
        for n in [Int.min, -1, s.tick + 1, Int.max] { #expect(!sane { $0.dynamic.tick = n }) }
        #expect(!sane { $0.dynamic.tick -= 1 })
        for n in [Int.min, Int.max] {
            #expect(!sane { $0.step = n; $0.dynamic.step = n; $0.dynamic.tick = n })
            #expect(!sane { $0.dynamic.pending?.tick = n })
            #expect(!sane { $0.dynamic.notes.afterBlock = PendingContact(kind: .dig, team: .home, athlete: nil, tick: n) })
            #expect(!sane {
                $0.dynamic.notes.block = BlockWindow(id: ContactID(raw: 1), owner: HumanID(raw: 1), athlete: AthleteID(team: .home, index: 1),
                                                     attack: ContactID(raw: 2), attackTick: n)
            })
            #expect(!sane { $0.dynamic.serveTick = n })
            for phase in [Phase.preServe(untilTick: n), .deadBall(untilTick: n), .huddle(untilTick: n), .dispute(untilTick: n)] {
                #expect(!sane { $0.dynamic.phase = phase })
            }
        }
    }

    @Test func applyRestores() {
        let s1 = busyState(seed: 3)
        var s2 = GameState(settings: s1.settings)
        #expect(s2 != s1)
        // Slow time with it.
        #expect(s1.step > s1.tick && s1.slow != SlowTime())
        s2.apply(s1.dynamic())
        #expect(s2 == s1)
        // And big plays.
        var big = busyState(seed: 3, bigPlays: .all)
        big.bigPlays.newest = BigPlay(kind: .dig, athlete: AthleteID(team: .home, index: 6), spot: .zero, bits: 9, startStep: big.step,
                                      steps: 54, returnSteps: 30)
        big.bigPlays.dime = BigPlays.Dime(athlete: AthleteID(team: .home, index: 6), contact: ContactID(raw: 4), step: 3)
        var s5 = GameState(settings: big.settings)
        s5.apply(big.dynamic())
        #expect(s5 == big)
        // A team's system changed in the first huddle: the rosters follow the settings.
        var settings = s1.settings
        settings.teams[1].system = .sixTwo
        let s3 = GameState(settings: settings, humans: s1.humans)
        var s4 = GameState(settings: s1.settings, humans: s1.humans)
        s4.apply(s3.dynamic())
        #expect(s4 == s3)
    }
}
