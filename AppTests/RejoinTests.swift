import Foundation
import Network
import SpikeCore
import SpikeNet
import QuartzCore
import Testing
@testable import SpikeJam

/// The Wi-Fi between a guest and the host: it passes packets on, and can lose them all for a while,
/// either way or both. Each connection the guest makes goes on to the host as one of its own.
final class Wifi: @unchecked Sendable {
    let near = LocalTransport(hosting: nil)
    private let host: NWEndpoint
    private let lock = NSLock()
    private var far: [PeerID: LocalTransport] = [:]
    private var losesUp = false, losesDown = false

    init(to host: NWEndpoint) {
        self.host = host
        near.onReceive = { [weak self] d, peer in self?.up(d, from: peer) }
    }

    /// Loses what the guest sends (`up`) and what the host does (`down`).
    func lose(up: Bool, down: Bool) { lock.withLock { (losesUp, losesDown) = (up, down) } }

    var isDown: Bool { lock.withLock { losesUp || losesDown } }

    private func up(_ d: Data, from peer: PeerID) {
        let t: LocalTransport? = lock.withLock {
            if losesUp { return nil }
            if let t = far[peer] { return t }
            let t = LocalTransport(connectingTo: host)
            t.onReceive = { [weak self] d, _ in
                guard let self, !self.lock.withLock({ self.losesDown }) else { return }
                self.near.send(d, to: peer)
            }
            far[peer] = t
            return t
        }
        t?.send(d, to: LocalTransport.hostPeer)
    }

    func close() {
        near.close()
        for t in lock.withLock({ Array(far.values) }) { t.close() }
    }
}

/// A guest whose Wi-Fi drops mid-match: the host's bot takes over after a second, and once the Wi-Fi is back
/// the guest is too, at once. Both phones say what's going on.
@MainActor
@Suite(.serialized) struct RejoinTests {
    /// The longest a guest stays out once packets get through again, in seconds.
    static let soon = 0.9
    /// Real time: a slow Mac's hold-ups are then no longer to the phones than they are to it.
    static let realTime = Duration.milliseconds(8)

    struct Drop: CustomTestStringConvertible {
        var seconds: Double
        /// Only what the guest sends is lost: it still hears the host.
        var oneWay = false
        var testDescription: String { "\(seconds) s \(oneWay ? "one way" : "both ways")" }
    }

    /// A match under way, with a rally on.
    private func rally() async throws -> (rig: NetRig, wifi: Wifi, human: HumanID) {
        var settings = MatchSettings()
        settings.seed = 4
        let rig = try await NetRig(settings: settings, guestTeam: .home, guestPick: .athlete(AthleteID(team: .home, index: 2)),
                                   throughWifi: true)
        #expect(await rig.lobby())
        #expect(rig.start() != nil)
        #expect(await rig.run(until: 3) { rig.guestClient?.snapshotStep != nil }, rig.status)
        let h = try #require(rig.guestClient?.human, rig.status)
        #expect(await rig.run(until: 30) { rig.server.state.phase == .rally && rig.server.state.human(h)?.pick != .ball }, rig.status)
        rig.pace = Self.realTime
        return (rig, try #require(rig.wifi), h)
    }

    private func guestBanner(_ rig: NetRig) -> String? { NetMatch(guest: rig.guest).status(now: rig.now).banner }
    private func hostBanner(_ rig: NetRig) -> String? { NetMatch(host: rig.host).status(now: rig.now).banner }

    /// The guest is in the match and hears it.
    private func isIn(_ rig: NetRig, _ h: HumanID) -> Bool {
        rig.server.state.human(h) != nil && rig.server.connected.count == 2 && (rig.guestClient?.snapshotStep ?? 0) > rig.server.state.step - 8
    }

    /// Short drops and long ones, in a rally.
    @Test(arguments: [Drop(seconds: 1.02), Drop(seconds: 1.1), Drop(seconds: 1.02, oneWay: true), Drop(seconds: 1.3, oneWay: true),
                      Drop(seconds: 2), Drop(seconds: 2, oneWay: true), Drop(seconds: 6.5), Drop(seconds: 6.5, oneWay: true)])
    func backAtOnce(drop: Drop) async throws {
        let (rig, wifi, h) = try await rally()
        defer { rig.close() }
        let drops = rig.host.drops
        wifi.lose(up: true, down: !drop.oneWay)
        // How long a bot has played for the guest with nothing on its screen about it.
        var untold = 0.0, longestUntold = 0.0
        let watch = {
            untold = rig.server.state.human(h) == nil && guestBanner(rig) == nil ? untold + NetRig.frame : 0
            longestUntold = max(longestUntold, untold)
        }
        // What it sent before that still counts as hearing from it.
        await rig.landed()
        #expect(await rig.run(until: 1.5) { watch(); return rig.host.drops > drops }, rig.status)
        _ = await rig.run(until: drop.seconds - ServerLoop.dropAfter) { watch(); return false }
        #expect(rig.host.drops == drops + 1 && rig.server.state.human(h) == nil, rig.status)
        #expect(hostBanner(rig) == "KONG KOALA DROPPED · A BOT TOOK OVER")
        if drop.seconds > 1.5 { #expect(guestBanner(rig) == "CONNECTION LOST · GETTING YOU BACK IN…") }

        wifi.lose(up: false, down: false)
        let back = rig.now
        #expect(await rig.run(until: 10) { watch(); return isIn(rig, h) }, rig.status)
        print("rejoin after \(drop.testDescription): \(String(format: "%.2f", rig.now - back)) s, untold \(String(format: "%.2f", longestUntold)) s")
        #expect(rig.now - back < Self.soon, rig.status)
        #expect(longestUntold < 0.8)
        // The same player on the same team, on the ball until the next huddle.
        #expect(rig.guestClient?.human == h && rig.server.state.human(h)?.team == .home && rig.server.state.human(h)?.pick == .ball)
        #expect(await rig.run(until: 1) { guestBanner(rig) == "YOU'RE BACK IN" && hostBanner(rig) == "KONG KOALA IS BACK IN" }, rig.status)
        // For good, and then the messages go.
        let reconnects = rig.guest.reconnects
        await rig.run(seconds: 5)
        #expect(rig.host.drops == drops + 1 && rig.guest.reconnects == reconnects, rig.status)
        #expect(await rig.run(until: 1) { isIn(rig, h) }, rig.status)
        #expect(guestBanner(rig) == nil && hostBanner(rig) == nil)
    }

    /// The host hears the guest, which hears nothing: it asks to be let in over and over. The host doesn't
    /// say it's back until it's playing.
    @Test func hostUnheard() async throws {
        let (rig, wifi, h) = try await rally()
        defer { rig.close() }
        wifi.lose(up: false, down: true)
        var told: Set<String?> = []
        _ = await rig.run(until: 6) { told.insert(hostBanner(rig)); return false }
        #expect(rig.host.drops > 1, rig.status)
        #expect(told == [nil, "KONG KOALA DROPPED · A BOT TOOK OVER"])
        #expect(guestBanner(rig) == "CONNECTION LOST · GETTING YOU BACK IN…")
        wifi.lose(up: false, down: false)
        #expect(await rig.run(until: 1.5) { isIn(rig, h) && hostBanner(rig) == "KONG KOALA IS BACK IN" }, rig.status)
        #expect(guestBanner(rig) == "YOU'RE BACK IN")
    }

    /// Two guests have the same nickname, and one drops: the other playing on doesn't mean it's back.
    @Test func namesakes() async throws {
        let (rig, wifi, h) = try await rally()
        defer { rig.close() }
        let port = try #require(rig.host.port.flatMap { NWEndpoint.Port(rawValue: $0) })
        let other = GuestSession(identity: NetIdentity(nickname: "Kong Koala", token: 3),
                                 host: NearbyHost(name: "Pancake Otter", endpoint: .hostPort(host: "127.0.0.1", port: port)),
                                 team: .away, now: rig.now)
        defer { other.leave() }
        func play() { _ = other.loop.advance(to: rig.now) }
        #expect(await rig.run(until: 5) {
            play()
            return other.loop.inner.map { rig.server.buffer(of: $0.human) != nil } ?? false
        }, rig.status)
        wifi.lose(up: true, down: true)
        #expect(await rig.run(until: 2) { play(); return rig.host.dropped == ["Kong Koala"] }, rig.status)
        var told: Set<String?> = []
        _ = await rig.run(until: 1) { play(); told.insert(hostBanner(rig)); return false }
        #expect(told == ["KONG KOALA DROPPED · A BOT TOOK OVER"])
        #expect(rig.server.state.human(h) == nil && other.phase == .playing)
        wifi.lose(up: false, down: false)
        #expect(await rig.run(until: 1.5) { play(); return hostBanner(rig) == "KONG KOALA IS BACK IN" }, rig.status)
    }

    /// The guest's app was off screen for a minute: it comes back to the match, not to a host that left.
    @Test func awayForAMinute() async throws {
        let (rig, _, h) = try await rally()
        defer { rig.close() }
        rig.guest.loop.pause()
        rig.now += 60
        rig.guest.loop.resume(at: rig.now)
        // The old connection still looks fine until it has played on, so wait for the host to let it in.
        #expect(await rig.run(until: 3) { rig.guest.standing(now: rig.now) == .back && isIn(rig, h) }, rig.status)
        #expect(rig.guest.phase == .playing)
    }

    /// Bad Wi-Fi: it drops again just after the guest is back.
    @Test func dropsAgain() async throws {
        let (rig, wifi, h) = try await rally()
        defer { rig.close() }
        let drops = rig.host.drops
        for k in 1...3 {
            wifi.lose(up: true, down: true)
            await rig.run(seconds: 1.5)
            #expect(rig.host.drops == drops + k, rig.status)
            wifi.lose(up: false, down: false)
            #expect(await rig.run(until: Self.soon) { isIn(rig, h) }, rig.status)
            await rig.run(seconds: 0.3)
        }
    }

    /// A hold-up too short for the bot: the guest hears it's waiting, keeps its pick, and stays on the same
    /// connection.
    @Test func shortHoldUp() async throws {
        let (rig, wifi, h) = try await rally()
        defer { rig.close() }
        let pick = rig.server.state.human(h)?.pick, drops = rig.host.drops, reconnects = rig.guest.reconnects
        wifi.lose(up: true, down: true)
        #expect(await rig.run(until: 0.9) { guestBanner(rig) == "WAITING FOR THE HOST…" }, rig.status)
        wifi.lose(up: false, down: false)
        #expect(await rig.run(until: 1) { guestBanner(rig) == nil }, rig.status)
        #expect(hostBanner(rig) == nil)
        await rig.run(seconds: 2)
        #expect(rig.host.drops == drops && rig.guest.reconnects == reconnects && rig.server.state.human(h)?.pick == pick, rig.status)
    }

    /// The guest's time-out card is up as its Wi-Fi drops: it gets back in behind the card, which stays.
    @Test func inATimeOut() async throws {
        let rig = try await NetRig(settings: MatchSettings(), guestTeam: .away, throughWifi: true, now: CACurrentMediaTime())
        defer { rig.close() }
        let wifi = try #require(rig.wifi)
        /// The host's phone, in real time as the guest's screen is, for `frames` at most.
        func play(_ frames: Int = .max, onScreen: Bool = true, until done: () -> Bool = { false }) async -> Bool {
            var n = 0
            while !done(), !Task.isCancelled {
                n += 1
                if n > frames { return false }
                rig.now = CACurrentMediaTime()
                if let loop = rig.hostLoop { _ = loop.advance(to: rig.now) } else { rig.host.pump(now: rig.now) }
                if !onScreen { _ = rig.guest.loop.advance(to: rig.now) }
                try? await Task.sleep(for: .milliseconds(8))
            }
            return true
        }
        #expect(await play(1000, onScreen: false) { rig.host.present.count == 1 && rig.guest.phase == .lobby })
        #expect(rig.start() != nil)
        #expect(await play(1000, onScreen: false) { rig.guestClient?.snapshotStep != nil }, rig.status)
        let h = try #require(rig.guestClient?.human)
        // The host plays on while the guest's match comes up.
        let host = Task { await play() }
        defer { host.cancel() }
        try await onScreen(.network(NetMatch(guest: rig.guest))) { match in
            await until { isIn(rig, h) }
            #expect(!match.leavesFromCorner() && match.timeOut.phase == .card)
            let drops = rig.host.drops, reconnects = rig.guest.reconnects
            wifi.lose(up: true, down: true)
            await until { rig.host.drops > drops }
            await until { match.net.state.banner == "CONNECTION LOST · GETTING YOU BACK IN…" }
            #expect(match.net.state.banner == "CONNECTION LOST · GETTING YOU BACK IN…")
            #expect(match.timeOut.phase == .card)
            wifi.lose(up: false, down: false)
            await until { isIn(rig, h) }
            #expect(isIn(rig, h) && rig.guest.reconnects > reconnects && match.timeOut.phase == .card, rig.status)
            #expect(match.playOn() && match.timeOut.phase == nil)
        }
    }

    /// A guest coming back connects a moment before its `join` arrives. The host tidying up its connections
    /// just then leaves it alone.
    @Test func newConnectionsAreLeftAlone() async throws {
        let host = HostSession(identity: NetIdentity(nickname: "Pancake Otter", token: 1), settings: MatchSettings(), advertise: false)
        defer { host.close() }
        await until { host.port != nil }
        let port = try #require(host.port.flatMap { NWEndpoint.Port(rawValue: $0) })
        host.pump(now: 0)
        let guest = LocalTransport(connectingTo: .hostPort(host: "127.0.0.1", port: port))
        defer { guest.close() }
        let heard = Locked(0)
        guest.onReceive = { _, _ in heard.add() }
        // Its first packet, and the host's cleanup before the next.
        guest.send(Data([0]), to: LocalTransport.hostPeer)
        await until { host.local.peers.count == 1 }
        let peers = host.local.peers
        host.pump(now: 2.1)
        #expect(peers.count == 1 && host.local.peers == peers)
        // Its `join` still counts, on the same connection.
        guest.send(LobbyMessage.join(nickname: "Kong Koala", token: 2, team: .away, version: Wire.version).encoded(),
                   to: LocalTransport.hostPeer)
        var now = 2.1
        await until { now += 0.01; host.pump(now: now); return heard.value > 0 }
        #expect(host.present.map(\.peer) == peers && heard.value > 0)
        // One it knows goes at the first cleanup once nobody's using it: a 1.0 guest that was dropped only
        // connects again when that happens.
        host.pump(now: 20)
        #expect(host.local.peers.isEmpty)
    }
}
