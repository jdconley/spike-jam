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
        try #require(sounds.isRunning)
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
        try #require(music.engine.isRunning)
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

            host.cameBack()
            host.playOn()
            await until { host.timeOut.phase == nil }
            #expect(!loop.isPaused)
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
