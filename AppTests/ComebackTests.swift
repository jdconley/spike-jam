import AVFoundation
import Foundation
import SpikeCore
import SwiftUI
import Testing
import UIKit
@testable import SpikeJam

/// Coming back: the sound after a call or a change of headphones, and the match after a break.
@MainActor
@Suite(.serialized) struct ComebackTests {
    /// iOS stops the engine for a call, and when headphones come or go. A second later at most, there's sound
    /// again.
    @Test func soundsComeBack() async throws {
        let sounds = Sounds()
        sounds.start()
        // A Mac in CI may have no sound at all.
        guard sounds.isRunning else { return }
        try await Task.sleep(for: .seconds(1.1))
        sounds.engine.stop()
        #expect(!sounds.isRunning)
        sounds.play([.floor])
        #expect(sounds.isRunning)
        // Stopped for good, it stays so.
        sounds.stop()
        sounds.play([.floor])
        #expect(!sounds.isRunning && !sounds.keepUp())
    }

    @Test func musicComesBack() async throws {
        let music = Soundtrack()
        music.start()
        music.play(.night)
        guard music.engine.isRunning else { return }
        try await Task.sleep(for: .seconds(1.1))
        music.engine.stop()
        music.keepUp()
        #expect(music.engine.isRunning && music.playing == .night)
        music.stop()
        music.keepUp()
        #expect(!music.engine.isRunning)
    }

    /// A match on screen, in a window of its own.
    private func onScreen(_ mode: MatchMode, _ act: (MatchHost) async throws -> Void) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = MatchHost(mode: mode)
        window.rootViewController = UIHostingController(rootView: MatchView(host: host, exit: {}))
        window.makeKeyAndVisible()
        await until { host.loop?.isRunning == true }
        try await act(host)
        window.rootViewController = UIViewController()
        await until { host.loop?.isRunning != true }
    }

    private func until(_ done: () -> Bool) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// The main thread, held up.
    private func block(for seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private var arcade: MatchMode { .arcade(StartChoices().arcadeSettings(seed: 3)) }

    /// The corner button stops the match dead, sound and all, and PLAY ON goes on from the same step.
    @Test func timeOutStops() async throws {
        try await onScreen(arcade) { host in
            let loop = try #require(host.loop)
            #expect(host.canCallTimeOut)
            host.callTimeOut()
            #expect(host.timeOut.phase == .card && loop.isPaused && !host.sounds.isRunning && host.pad?.isFrozen == true)
            let step = loop.client.current.step
            try await Task.sleep(for: .milliseconds(400))
            #expect(loop.client.current.step == step)
            // Nobody has served: there's no ball to get ready for.
            #expect(host.playOn())
            #expect(host.timeOut.phase == nil && !loop.isPaused && host.pad?.isFrozen == false)
            await until { loop.client.current.step > step }
            #expect(loop.client.current.step - step < 60)
            #expect(!host.playOn())
        }
    }

    /// Back from another app with the ball in the air: the match has waited, and counts you in.
    @Test func awayAndBack() async throws {
        try await onScreen(arcade) { host in
            let loop = try #require(host.loop), pad = try #require(host.pad)
            // Your toss, from the first tap that finds a serve to make.
            await until {
                pad.down(.action, at: CACurrentMediaTime())
                return loop.client.current.serveToss != nil || loop.client.current.phase == .rally && !CourtScene.isServeWaiting(loop.client.current)
            }
            host.wentAway()
            #expect(loop.isPaused && host.timeOut.phase == .card)
            let step = loop.client.current.step
            host.cameBack()
            try await Task.sleep(for: .milliseconds(300))
            #expect(loop.isPaused && host.timeOut.phase == .card && loop.client.current.step == step)

            host.playOn()
            #expect(host.timeOut.phase == .count(3) && loop.isPaused)
            // Gone again in the middle of the count: that's off.
            host.wentAway()
            #expect(host.timeOut.phase == .card)
            try await Task.sleep(for: .seconds(2))
            #expect(host.timeOut.phase == .card && loop.client.current.step == step)

            // Or just as a number was up, with the phone too busy to say so: that doesn't count on behind the card.
            host.playOn()
            await until { host.timeOut.phase != .count(3) }
            block(for: TimeOut.beat + 0.1)
            let left = loop.client.current.step
            host.wentAway()
            try await Task.sleep(for: .seconds(1))
            #expect(host.timeOut.phase == .card && loop.isPaused && loop.client.current.step == left)

            host.cameBack()
            host.playOn()
            await until { host.timeOut.phase == nil }
            #expect(!loop.isPaused)
        }
    }

    /// A card left up when the match ended doesn't come back over the next one.
    @Test func timeOutGoesWithItsMatch() async throws {
        try await onScreen(arcade) { host in
            host.callTimeOut()
            #expect(host.timeOut.phase == .card)
            host.playAgain()
            #expect(host.timeOut.phase == nil && host.canCallTimeOut)
        }
    }

    /// On the same Wi-Fi the others play on behind the card.
    @Test func networkTimeOut() async throws {
        let rig = try await NetRig(settings: MatchSettings(), guestTeam: .away)
        defer { rig.close() }
        #expect(await rig.lobby())
        _ = try #require(rig.start())
        try await onScreen(.network(NetMatch(host: rig.host))) { host in
            let loop = try #require(host.loop)
            #expect(!host.pauses && !host.leavesFromCorner())
            #expect(host.timeOut.phase == .card && !loop.isPaused && host.sounds.isRunning == host.sounds.engine.isRunning)
            let step = loop.client.current.step
            await until { loop.client.current.step > step }
            #expect(loop.client.current.step > step)
            host.playOn()
            #expect(host.timeOut.phase == nil && !loop.isPaused)
        }
    }

    /// Between a chapter's last point and the story, the corner button can't take the win away. Once a free
    /// match is over, it leaves.
    @Test func cornerAtTheEnd() async throws {
        try await onScreen(arcade) { host in
            var finished = false
            host.onMissionOver = { _ in finished = true }
            #expect(host.pauses && !host.isSettling && !host.leavesFromCorner() && host.timeOut.phase == .card)
            host.playOn()
            host.result.winner = .home
            #expect(!host.pauses && host.leavesFromCorner())
            host.endMission(Outcome(mission: .walkOn, won: true, home: 5, away: 3, touches: 20, clean: 15, perfects: 6, bestCombo: 5), after: 0.2)
            #expect(!host.leavesFromCorner() && host.timeOut.phase == nil)
            await until { finished }
            #expect(finished)
        }
    }

    /// The last point's down and its big play is still on: the win's in the bag, so the corner button waits.
    @Test func cornerWaitsForTheResult() async throws {
        try await onScreen(arcade) { host in
            let loop = try #require(host.loop)
            var s = loop.client.current
            s.phase = .matchOver
            loop.replace(client: LocalClientLoop(state: s) { _, _ in [] })
            #expect(host.isSettling && !host.leavesFromCorner() && host.timeOut.phase == nil)
            // Leaving the app still stops it.
            host.wentAway()
            #expect(host.timeOut.phase == .card && loop.isPaused)
            host.playAgain()
            #expect(!host.isSettling && host.timeOut.phase == nil)
        }
    }

    /// Nobody's playing a demo, so it doesn't wait for anybody.
    @Test func demosPlayOn() async throws {
        try await onScreen(.assist(StartChoices().matchSettings(seed: 3))) { host in
            #expect(!host.hasTimeOuts && !host.canCallTimeOut)
            host.wentAway()
            #expect(host.timeOut.phase == nil && host.loop?.isPaused == true)
            host.cameBack()
            #expect(host.loop?.isPaused == false)
        }
    }

    /// A gamepad's Menu calls a time-out and ends it, and so does A.
    @Test func gamepadTimeOut() async throws {
        try await onScreen(arcade) { host in
            let pad = try #require(host.controller), gamepad = NSObject()
            pad.menu(true)
            #expect(host.timeOut.phase == .card)
            pad.menu(true)
            #expect(host.timeOut.phase != .card)
            await until { host.timeOut.phase == nil }
            pad.menu(true)
            #expect(host.timeOut.phase == .card)
            pad.button(.a, true, at: CACurrentMediaTime(), from: ObjectIdentifier(gamepad))
            #expect(host.timeOut.phase != .card)
        }
    }

    /// Text on an iPad is as much bigger as its screen, and on a phone it's as it was.
    @Test func bigScreens() {
        for l in phoneLayouts { #expect(l.scale == 1 && l.topBand == 44) }
        #expect(HUDLayout(size: CGSize(width: 956, height: 440)).scale == 1)
        #expect(HUDLayout(size: CGSize(width: 1133, height: 744)).scale == 1.2)
        for size in [CGSize(width: 1376, height: 1032), CGSize(width: 1032, height: 1376)] {
            let l = HUDLayout(size: size)
            #expect(l.scale == 1.6)
            #expect(l.menuRect.maxX < l.promptRect.minX && l.promptRect.maxX < l.scoreRect.minX && l.promptRect.width > 300)
            #expect(l.tipRect.minY >= l.menuRect.maxY && l.readyRect.maxX < size.width && l.readyRect.maxY < size.height)
        }
    }
}
