import Foundation
import Network
import SpikeCore
import SpikeNet
import Testing
@testable import SpikeJam

/// A `SimHuman` behind a reference, for a client loop's input source.
final class SimBox {
    var sim: SimHuman
    init(_ sim: SimHuman) { self.sim = sim }
}

/// A hosting phone and a guest phone in one process, over real `LocalTransport`s on 127.0.0.1.
/// Time is virtual, a display frame (1/120 s) at a step, with a moment of real time between
/// frames for the packets to cross the loopback; so a minute of play takes seconds. When packets
/// are held up (a busy Mac), virtual time slows down for them.
@MainActor
final class NetRig {
    static let frame = 1.0 / 120
    var now = 1000.0
    let host: HostSession
    let guest: GuestSession
    private(set) var hostLoop: HostClientLoop?
    /// The host's game loop is paused (its app left the screen): its frames don't run.
    var hostPaused = false
    var lateFrames = 0, frames = 0, wasLate = false
    var hostSim: SimBox?
    var guestSims: [HumanID: SimBox] = [:]
    /// Packets each phone had received, and when it last had one.
    private var hostHeard = (count: -1, at: 0.0), guestHeard = (count: -1, at: 0.0)

    init(settings: MatchSettings, guestTeam: TeamSide, hostTeam: TeamSide = .home, guestPick: Pick = .ball,
         versions: (guest: Int, host: Int) = (Wire.version, Wire.version)) async throws {
        host = HostSession(identity: NetIdentity(nickname: "Pancake Otter", token: 1), settings: settings, advertise: false,
                           version: versions.host)
        host.hostTeam = hostTeam
        let deadline = Date().addingTimeInterval(5)
        while host.port == nil && Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
        let port = try #require(host.port.flatMap { NWEndpoint.Port(rawValue: $0) })
        guest = GuestSession(identity: NetIdentity(nickname: "Kong Koala", token: 2),
                             host: NearbyHost(name: "Pancake Otter", endpoint: .hostPort(host: "127.0.0.1", port: port)),
                             team: guestTeam, now: now, version: versions.guest)
        guest.onLoop = { [unowned self] loop in
            let sim = self.guestSims[loop.human] ?? SimBox(SimHuman(id: loop.human, team: guestTeam, skill: 0.85, pick: guestPick, seed: 7))
            self.guestSims[loop.human] = sim
            loop.inputSource = { s in sim.sim.inputs(for: s) }
        }
    }

    /// Plays the lobby until the host has the guest and the guest has the room.
    func lobby() async -> Bool {
        await run(until: 5) { self.host.present.count == 1 && self.guest.phase == .lobby }
    }

    func start(seed: UInt64 = 9, hostSkill: Float = 0.85) -> HostClientLoop? {
        guard let loop = host.start(seed: seed), let h = host.hostHuman else { return nil }
        let sim = SimBox(SimHuman(id: h, team: host.hostTeam, skill: hostSkill, seed: 3))
        hostSim = sim
        loop.own.inputSource = { s in sim.sim.inputs(for: s) }
        hostLoop = loop
        return loop
    }

    func frame() async {
        now += Self.frame
        if !hostPaused {
            if let hostLoop { _ = hostLoop.advance(to: now) } else { host.pump(now: now) }
        }
        _ = guest.loop.advance(to: now)
        let late = packetsAreLate
        if late { lateFrames += 1 }
        frames += 1
        if frames % 120 == 0 || (late && !wasLate) {
            print("NET", Date().timeIntervalSince1970, "MB", footprintMB(), late ? "LATE" : "ok", "late frames", lateFrames, hostLoop == nil ? "lobby" : status.rawValue)
        }
        wasLate = late
        try? await Task.sleep(for: late ? .milliseconds(25) : .microseconds(400))
    }

    /// The phones send to each other at least every 0.25 s, so one that has heard nothing for 0.4 s is
    /// owed a packet. A second of play is about 0.2 s here: at that speed a short hold-up on the loopback
    /// would look like a phone that went away.
    private var packetsAreLate: Bool {
        let phone = guest.connection.transport, h = host.local.received, g = phone.received
        let apart = guest.hostPaused || phone.state == .closed
        if apart || h != hostHeard.count { hostHeard = (h, now) }
        if apart || g != guestHeard.count { guestHeard = (g, now) }
        return now - min(hostHeard.at, guestHeard.at) > 0.4
    }

    /// Waits, in real time, for what the guest sent before it went to reach the host: a straggler would
    /// put off the host missing it.
    func landed() async {
        var last = -1
        while last != host.local.received {
            last = host.local.received
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    func run(seconds: Double) async {
        for _ in 0..<Int((seconds / Self.frame).rounded()) { await frame() }
    }

    /// Runs until `done` or `seconds` of virtual time; whether it got there.
    func run(until seconds: Double, _ done: () -> Bool) async -> Bool {
        var t = 0.0
        while !done() {
            if t > seconds { return false }
            await frame()
            t += Self.frame
        }
        return true
    }

    /// Where both phones are, for a failed check to say.
    var status: Comment {
        """
        at \(now - 1000) s, step \(server.state.step), \(server.state.phase); guest \(guest.phase), reconnects \(guest.reconnects), \
        transport \(guest.connection.transport.state), received \(guest.connection.transport.received), \
        snapshot \(guestClient?.snapshotStep ?? -1); host received \(host.local.received), peers \(host.local.peers.count), \
        drops \(host.drops), connected \(server.connected.count), pick \(String(describing: server.state.humans.map(\.pick)))
        """
    }

    var server: ServerLoop { host.server! }
    var guestClient: PredictingClientLoop? { guest.loop.inner }

    func close() {
        guest.leave()
        host.close()
    }
}

final class Locked: @unchecked Sendable {
    private var n: Int
    private let lock = NSLock()
    init(_ n: Int) { self.n = n }
    func add() { lock.withLock { n += 1 } }
    var value: Int { lock.withLock { n } }
}

@MainActor
@Suite(.serialized) struct LocalNetTests {
    /// Host and guest over real UDP on 127.0.0.1: the lobby, then a short match to the end, with
    /// a simulated human on each phone. No reconnects, nobody dropped, and the guest's state is
    /// the host's.
    @Test func loopbackMatch() async throws {
        var settings = MatchSettings()
        settings.pointsToWin = 2
        settings.winBy = 1
        let rig = try await NetRig(settings: settings, guestTeam: .away)
        defer { rig.close() }
        #expect(await rig.lobby())
        let room = try #require(rig.guest.room)
        #expect(room.players.map(\.nickname) == ["Pancake Otter", "Kong Koala"])
        #expect(room.you?.team == .away)
        #expect(room.host == "Pancake Otter")

        #expect(rig.start() != nil)
        #expect(await rig.run(until: 3) { rig.guest.phase == .playing && rig.guestClient?.snapshotStep != nil })
        let guestHuman = try #require(rig.guestClient?.human)
        #expect(guestHuman != rig.host.hostHuman)
        #expect(rig.server.state.human(guestHuman)?.team == .away)
        #expect(rig.server.state.settings.humanSides == [.home, .away])

        // Thirty seconds of play, then on to the end of the match.
        await rig.run(seconds: 30)
        #expect(rig.server.connected.count == 2)
        #expect(await rig.run(until: 240) { rig.server.state.phase == .matchOver })
        await rig.run(seconds: 1)
        #expect(rig.host.drops == 0)
        #expect(rig.guest.reconnects == 0)
        #expect((rig.server.stats[guestHuman]?.touchInputs ?? 0) > 0)
        let client = try #require(rig.guestClient)
        let stats = rig.server.stats[guestHuman]
        print("loopback match: \(rig.server.state.step) steps, score \(rig.server.state.score.points), guest touches \(stats?.touchInputs ?? 0), rewound \(stats?.rewound ?? 0), too late \(stats?.tooLate ?? 0), corrections \(client.corrections), clock jumps \(client.clockJumps)")
        #expect(client.state(at: rig.server.state.step) == rig.server.state)
        #expect(client.confirmedEvents == rig.hostLoop?.own.confirmedEvents)
    }

    /// Review Focus 4: the guest's Wi-Fi drops for 2 s. The host's AI takes over within a second;
    /// on a new connection the guest is the same human on the same team, its pick back to the
    /// ball, and it picks again at the next huddle.
    /// The same when the host's network stalls as the guest comes back.
    @Test(arguments: [0, 0.7]) func rejoin(stall: Double) async throws {
        var settings = MatchSettings()
        settings.seed = 4
        let pick = Pick.athlete(AthleteID(team: .home, index: 2))
        let rig = try await NetRig(settings: settings, guestTeam: .home, guestPick: pick)
        defer { rig.close() }
        #expect(await rig.lobby())
        #expect(rig.start() != nil)
        #expect(await rig.run(until: 3) { rig.guestClient?.snapshotStep != nil }, rig.status)
        let h = try #require(rig.guestClient?.human, rig.status)
        // Past the first huddle: the guest picked its athlete.
        #expect(await rig.run(until: 15) { rig.server.state.human(h)?.pick == pick }, rig.status)
        await rig.run(seconds: 3)
        let firstClient = rig.guestClient

        rig.guest.disconnect()
        await rig.landed()
        await rig.run(seconds: 1.2)
        #expect(rig.host.drops == 1, rig.status)
        #expect(rig.server.state.human(h) == nil, rig.status)
        #expect(rig.host.dropped == ["Kong Koala"], rig.status)
        await rig.run(seconds: 0.8)

        rig.guest.reconnect(now: rig.now)
        if stall > 0 {
            let receive = rig.host.local.onReceive, stalled = Locked(0)
            rig.host.local.onReceive = { d, peer in
                if stalled.value == 0 { stalled.add(); Thread.sleep(forTimeInterval: stall) }
                receive?(d, peer)
            }
        }
        #expect(await rig.run(until: 3) { rig.guestClient !== firstClient && rig.guestClient?.snapshotStep != nil }, rig.status)
        #expect(rig.guestClient?.human == h, rig.status)
        let slot = try #require(rig.server.state.human(h), rig.status)
        #expect(slot.team == .home, rig.status)
        #expect(slot.pick == .ball, rig.status)
        #expect(rig.host.dropped.isEmpty, rig.status)
        #expect(rig.server.connected.count == 2, rig.status)
        // The next huddle, the guest picks again.
        #expect(await rig.run(until: 90) { rig.server.state.human(h)?.pick == pick }, rig.status)
    }

    /// A match's worth of packets through the links on a network thread (its stack is small): a
    /// handler kept in a `Mutex` of the closure itself grew a thunk per call and overflowed it.
    @Test func manyPacketsThroughTheLinks() async {
        let local = LocalTransport(hosting: nil)
        defer { local.close() }
        let guest = GuestLink(transport: local)
        let net = SimNetwork()
        let host = HostLink(local: local, net: net, serverEnd: net.endpoint(), ownEnd: net.endpoint())
        let count = Locked(0)
        guest.onReceive = { _, _ in count.add() }
        host.onReceive = { _, _ in count.add() }
        let packet = Data([Wire.format, 1, 2, 3])
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue(label: "test.network").async {
                for _ in 0..<100_000 {
                    guest.deliver(packet)
                    host.deliver(packet, from: PeerID(raw: 9))
                }
                done.resume()
            }
        }
        #expect(count.value == 200_000)
    }

    /// Two phones on different versions, over real UDP: the guest hears whose is older and where to update
    /// it, in words that are right on the App Store and on TestFlight.
    @Test(arguments: [(5, 6), (6, 5)]) func versionsDiffer(guestVersion: Int, hostVersion: Int) async throws {
        let rig = try await NetRig(settings: MatchSettings(), guestTeam: .away, versions: (guestVersion, hostVersion))
        defer { rig.close() }
        #expect(await rig.run(until: 5) { if case .refused = rig.guest.phase { true } else { false } })
        guard case .refused(let why) = rig.guest.phase else { return }
        #expect(why.hasPrefix(guestVersion < hostVersion ? "Your Spike Jam is older than Pancake Otter's."
                                                         : "Pancake Otter's Spike Jam is older than yours."))
        #expect(why.contains("App Store") && why.contains("TestFlight if") && !why.contains("Update both"))
        #expect(rig.host.present.isEmpty)
    }

    /// A host on 1.0 or before refuses in the old words, for TestFlight alone. The guest puts them right.
    @Test func olderHostRefuses() async throws {
        let old = LocalTransport(hosting: nil)
        defer { old.close() }
        let deadline = Date().addingTimeInterval(5)
        while old.port == nil && Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
        let port = try #require(old.port.flatMap { NWEndpoint.Port(rawValue: $0) })
        let room = Room(host: "Pancake Otter", gameType: .mens, tempo: .fast, difficulty: .easy, bigPlays: .all, players: [],
                        started: false, refused: "That phone has another version of Spike Jam. Update both from TestFlight.")
        old.onReceive = { [weak old] _, peer in old?.send(LobbyMessage.room(room).encoded(), to: peer) }
        let guest = GuestSession(identity: NetIdentity(nickname: "Kong Koala", token: 2),
                                 host: NearbyHost(name: "Pancake Otter", endpoint: .hostPort(host: "127.0.0.1", port: port)), now: 0)
        defer { guest.leave() }
        for i in 0..<500 {
            guest.pump(now: Double(i) * 0.01)
            if case .refused = guest.phase { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(guest.phase == .refused("Pancake Otter's Spike Jam is older than yours. They can update it in the App Store, "
                                        + "or in TestFlight if they're a tester. Then join again."))
        // Anything else a host says is shown as it is.
        #expect(VersionMismatch.reworded("This match is full.", host: "Pancake Otter") == "This match is full.")
    }

    /// Nicknames come from the list (spec §5.6): nothing typed, nothing from the device.
    @Test func nicknamesNotTyped() {
        var rng = SeededRNG(seed: 42)
        var seen = Set<String>()
        for _ in 0..<2000 {
            let n = Nicknames.random(rng: &rng)
            #expect(Nicknames.all.contains(n))
            seen.insert(n)
        }
        #expect(seen.count > 300)
        #expect(Nicknames.all.count == Set(Nicknames.all).count)
        #expect(Nicknames.all.allSatisfy { $0.count <= 20 && $0.allSatisfy { $0.isLetter || $0 == " " } })
        for n in Nicknames.all.prefix(50) { #expect(Nicknames.reroll(n, rng: &rng) != n) }

        // A stored name that isn't on the list (typed somehow) is replaced.
        let defaults = try! #require(UserDefaults(suiteName: "LocalNetTests.\(UUID())"))
        defaults.set("Johnny Smith", forKey: NetIdentity.nicknameKey)
        let me = NetIdentity.load(defaults)
        #expect(Nicknames.all.contains(me.nickname))
        #expect(me.token != 0)
        #expect(NetIdentity.load(defaults) == me)
        #expect(NetIdentity.reroll(defaults).token == me.token)
    }
}

func footprintMB() -> Int {
    var info = task_vm_info_data_t()
    var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let r = withUnsafeMutablePointer(to: &info) { p in
        p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) }
    }
    return r == KERN_SUCCESS ? Int(info.phys_footprint >> 20) : -1
}
