import Foundation
import RealityKit
import SpikeCore
import SwiftUI
import Testing
import UIKit
@testable import SpikeJam

/// A match that's been left is gone: its host, scene, loop and the rest, whatever happened in it. (A RealityKit
/// scene for each match played adds up.)
@MainActor
@Suite struct MatchLifeTests {
    /// What has to go.
    private final class Remains {
        weak var host: MatchHost?
        weak var scene: CourtScene?
        weak var loop: GameLoop?
        weak var controller: ControllerInput?
        weak var sounds: Sounds?
        weak var hud: HUDModel?
        weak var director: CameraDirector?
        weak var client: AnyObject?
        weak var view: CourtARView?

        @MainActor
        init(_ host: MatchHost) {
            self.host = host
            scene = host.scene
            loop = host.loop
            controller = host.controller
            sounds = host.sounds
            hud = host.hud
            director = host.director
            client = host.loop?.client
        }

        var left: [String] {
            [("host", host as AnyObject?), ("scene", scene), ("loop", loop), ("controller", controller), ("sounds", sounds), ("hud", hud),
             ("director", director), ("client", client), ("view", view)].compactMap { $0.1 == nil ? nil : $0.0 }
        }
    }

    private static func settle(_ done: () -> Bool) async {
        for _ in 0..<100 where !done() { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// As the app does it: the match view on screen, a play on it and a match won and played again, then the
    /// menu.
    @Test(arguments: [false, true])
    func leftFromTheScreen(again: Bool) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        var settings = StartChoices().matchSettings(seed: 4)
        settings.gameType = .womens
        let staged = try #require(BigPlayStaging.find(.kill, settings: settings))
        var remains: Remains!
        do {
            let host = MatchHost(mode: .assist(settings)) { _, _ in staged.client() }
            window.rootViewController = UIHostingController(rootView: MatchView(host: host, exit: {}))
            window.makeKeyAndVisible()
            await Self.settle { host.bigPlays.play != nil }
            #expect(host.loop?.isRunning == true && host.bigPlays.play != nil)
            if again {
                host.result.winner = .home
                try? await Task.sleep(for: .milliseconds(200))
                host.playAgain()
                #expect(host.result.winner == nil)
                await Self.settle { host.bigPlays.play != nil }
            }
            remains = Remains(host)
            // Where the court's view is.
            var views: [UIView] = [window]
            while let v = views.popLast() {
                if let court = v as? CourtARView { remains.view = court }
                views += v.subviews
            }
            #expect(remains.left.count == 9)
        }
        window.rootViewController = UIViewController()
        await Self.settle { remains.left.isEmpty }
        #expect(remains.left == [])
        #expect(UIApplication.shared.isIdleTimerDisabled == false)
        window.isHidden = true
    }

    /// On the same Wi-Fi, the hosting phone's: played, played again, and closed.
    @Test func leftANetworkMatch() async throws {
        var settings = StartChoices().matchSettings(seed: 5)
        settings.difficulty = .easy
        let rig = try await NetRig(settings: settings, guestTeam: .away)
        #expect(await rig.lobby())
        _ = try #require(rig.host.start(seed: 9))
        weak var session: HostSession?
        weak var server: AnyObject?
        var remains: Remains!
        autoreleasepool {
            let net = NetMatch(host: rig.host)
            let host = MatchHost(mode: .network(net))
            let view = CourtARView(frame: CGRect(x: 0, y: 0, width: 874, height: 402), cameraMode: .nonAR, automaticallyConfigureSession: false)
            host.attach(to: view)
            for _ in 0..<30 { host.loop?.frame() }
            host.playAgain()
            for _ in 0..<30 { host.loop?.frame() }
            remains = Remains(host)
            remains.view = view
            server = rig.host.server
            session = rig.host
            host.stop()
            net.end()
        }
        await Self.settle { remains.host == nil && remains.scene == nil && remains.loop == nil }
        #expect(remains.left.filter { $0 != "client" } == [], "the session, which the rig holds, has the client")
        #expect(session != nil && server != nil)
    }
}
