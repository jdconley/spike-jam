import Foundation
import SpikeCore
import SpikeNet
import Testing
@testable import SpikeJam

/// Review Focus 5: the hosting phone leaves the screen (iOS doesn't let a host run in the
/// background). The match stops on both phones, the guest shows "Host paused", and both pick up
/// from the same step.
@MainActor
@Suite(.serialized) struct PauseTests {
    @Test func hostBackgroundPauses() async throws {
        var settings = MatchSettings()
        settings.seed = 8
        let rig = try await NetRig(settings: settings, guestTeam: .away)
        defer { rig.close() }
        #expect(await rig.lobby())
        let hostLoop = try #require(rig.start())
        await rig.run(seconds: 8)
        let client = try #require(rig.guestClient)
        #expect(!rig.guest.hostPaused)

        // The host's scene goes to the background: its game loop pauses the client loop.
        hostLoop.pause()
        rig.hostPaused = true
        let hostStep = rig.server.state.step
        #expect(await rig.run(until: 0.5) { rig.guest.hostPaused })
        let guestStep = client.predicted.step
        await rig.run(seconds: 2)
        #expect(rig.guest.hostPaused)
        #expect(client.predicted.step == guestStep)
        #expect(rig.server.state.step == hostStep)
        #expect(guestStep - hostStep <= 8)

        // Back: on from the step it stopped at, with nobody dropped and no reconnecting.
        rig.hostPaused = false
        hostLoop.resume(at: rig.now)
        #expect(await rig.run(until: 0.5) { !rig.guest.hostPaused })
        #expect(rig.server.state.step <= hostStep + 40)
        #expect(client.predicted.step <= guestStep + 40)
        await rig.run(seconds: 5)
        #expect(rig.guestClient === client)
        #expect(rig.guest.reconnects == 0)
        #expect(rig.host.drops == 0)
        #expect(rig.server.connected.count == 2)
        #expect(abs((client.snapshotStep ?? 0) - rig.server.state.step) <= 6)
    }

    /// A thumb lifted on the guest's phone while the host is paused, close to the contact, doesn't
    /// spend the window, and none comes down until the host is back.
    @Test func thumbsLetGoWhileTheHostIsPaused() async throws {
        var settings = MatchSettings()
        settings.seed = 8
        let rig = try await NetRig(settings: settings, guestTeam: .away)
        defer { rig.close() }
        #expect(await rig.lobby())
        let hostLoop = try #require(rig.start())
        await rig.run(seconds: 2)
        let client = try #require(rig.guestClient)
        let match = MatchHost(mode: .network(NetMatch(guest: rig.guest)))
        let pad = try #require(match.pad), sticks = try #require(match.sticks), human = try #require(match.human)
        let sink = Sink()
        pad.send = { sink.send($0, $1) }
        sticks.size = phoneLayouts[1].size
        // A hit of theirs, 100 ms off.
        var s = client.predicted
        let hitter = s.lineups[1].occupant(.z4, isServing: s.isServing(.away)), c = ContactID(raw: 900)
        s.phase = .rally
        s.pending = PendingContact(kind: .attack, team: .away, athlete: hitter, tick: s.tick + 6, id: c, owner: human)
        match.ownership.observe([.window(c, .attack, owner: human, contactStep: s.step + 6)], in: s)
        pad.update(s, time: s.realTime, now: 50)
        let p = CGPoint(x: 800, y: 300)
        sticks.began(p, t: 49.8, touch: 1)
        match.freeze()
        #expect(!pad.isFrozen && pad.choice?.actionDown == true)

        hostLoop.pause()
        rig.hostPaused = true
        #expect(await rig.run(until: 0.5) { rig.guest.hostPaused })
        match.freeze()
        #expect(pad.isFrozen)
        sticks.ended(p, t: 50.05, touch: 1)
        sticks.began(p, t: 50.06, touch: 2)
        sticks.ended(p, t: 50.07, touch: 2)
        #expect(sink.sent.isEmpty && sticks.sticks.isEmpty)

        rig.hostPaused = false
        hostLoop.resume(at: rig.now)
        #expect(await rig.run(until: 0.5) { !rig.guest.hostPaused })
        match.freeze()
        sticks.began(p, t: 50.08, touch: 3)
        sticks.ended(p, t: 50.1, touch: 3)
        #expect(sink.sent.count == 1)
    }

    /// A long pause: the guest connects again in case the host's sockets went while it was
    /// away, and rejoins the same slot when the host is back.
    @Test func longHostPauseRejoins() async throws {
        var settings = MatchSettings()
        settings.seed = 9
        let rig = try await NetRig(settings: settings, guestTeam: .home)
        defer { rig.close() }
        #expect(await rig.lobby())
        let hostLoop = try #require(rig.start())
        await rig.run(seconds: 6)
        let h = try #require(rig.guestClient?.human)

        hostLoop.pause()
        rig.hostPaused = true
        await rig.run(seconds: 8)
        #expect(rig.guest.hostPaused)
        #expect(rig.guest.reconnects >= 1)

        rig.hostPaused = false
        hostLoop.resume(at: rig.now)
        #expect(await rig.run(until: 3) { !rig.guest.hostPaused && rig.guestClient?.snapshotStep != nil && rig.server.connected.count == 2 })
        #expect(rig.guestClient?.human == h)
        #expect(rig.server.state.human(h)?.team == .home)
        await rig.run(seconds: 3)
        #expect(rig.server.connected.count == 2)
    }
}
