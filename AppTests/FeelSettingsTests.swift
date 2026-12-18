import Foundation
import SpikeCore
import Testing
@testable import SpikeJam

@MainActor
@Suite struct FeelSettingsTests {
    /// A turned-off group never plays; the rest still do.
    @Test func disabledGroupsAreDropped() {
        let cues: [Sounds.Cue] = [.ball(power: 0.5), .set, .perfect, .net, .floor, .crowd(level: 1),
                                  .whistle(.rallyEnd), .whistle(.serve), .squeak(volume: 0.5)]
        #expect(Sounds.filter(cues, enabled: Set(SoundGroup.allCases)) == cues)
        let noWhistle = Sounds.filter(cues, enabled: Set(SoundGroup.allCases).subtracting([.whistle]))
        #expect(!noWhistle.contains(.whistle(.rallyEnd)) && !noWhistle.contains(.whistle(.serve)))
        #expect(noWhistle.count == cues.count - 2)
        #expect(Sounds.filter(cues, enabled: [.squeaks]) == [.squeak(volume: 0.5)])
        #expect(Sounds.filter(cues, enabled: [.ball]) == [.ball(power: 0.5), .set, .perfect])
        #expect(Sounds.filter(cues, enabled: [.netFloor]) == [.net, .floor])
        #expect(Sounds.filter(cues, enabled: []).isEmpty)
    }

    /// Everything defaults to on; each group is its own `sound.<group>` key.
    @Test func storedPerGroupDefaultingOn() {
        let name = "FeelSettingsTests.\(UUID())"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        #expect(FeelSettings.enabled(in: d) == Set(SoundGroup.allCases))
        #expect(FeelSettings.hapticsOn(in: d))
        #expect(FeelSettings.volume(in: d) == 1)
        d.set(false, forKey: "sound.whistle")
        d.set(false, forKey: "sound.argument")
        d.set(false, forKey: FeelSettings.hapticsKey)
        d.set(0.4, forKey: FeelSettings.volumeKey)
        #expect(FeelSettings.enabled(in: d) == Set(SoundGroup.allCases).subtracting([.whistle, .argument]))
        #expect(!FeelSettings.hapticsOn(in: d))
        #expect(abs(FeelSettings.volume(in: d) - 0.4) < 1e-6)
        #expect(Set(SoundGroup.allCases.map(\.key)) == ["sound.ball", "sound.whistle", "sound.squeaks", "sound.crowd",
                                                         "sound.netFloor", "sound.argument", "sound.bigPlays", "sound.music"])
    }

    /// The thumbs aren't swapped until you say so, and how often you've done a touch well is kept for
    /// each touch.
    @Test func controls() {
        let name = "FeelSettingsTests.\(UUID())"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        #expect(!FeelSettings.swapThumbs(in: d))
        d.set(true, forKey: "controls.swapThumbs")
        #expect(FeelSettings.swapThumbs(in: d))
        #expect(FeelSettings.goodUses(.serve, in: d) == 0)
        FeelSettings.countGoodUse(.serve, in: d)
        FeelSettings.countGoodUse(.serve, in: d)
        #expect(FeelSettings.goodUses(.serve, in: d) == 2 && FeelSettings.goodUses(.set, in: d) == 0)
    }

    /// Tests, simulators and demo or art launches are silent unless `-sound` asks; a phone isn't, and
    /// the saved volume stays what it was.
    @Test func mutedRuns() {
        func volume(_ arguments: [String], simulator: Bool = false, testing: Bool = false) -> Float {
            FeelSettings.effectiveVolume(saved: 0.4, arguments: ["SpikeJam"] + arguments, simulator: simulator, testing: testing)
        }
        #expect(volume([]) == 0.4)
        #expect(volume(["-settings"]) == 0.4)
        #expect(volume(["-together", "host", "-auto"]) == 0.4)
        #expect(volume(["-demo", "assist"]) == 0)
        #expect(volume(["-cam", "0,1,2,3,4,5,6"]) == 0)
        #expect(volume([], simulator: true) == 0)
        #expect(volume([], testing: true) == 0)
        #expect(volume(["-sound"]) == 0.4)
        #expect(volume(["-demo", "solo", "-sound"], simulator: true, testing: true) == 0.4)
        // Here, now: a test run.
        let name = "FeelSettingsTests.\(UUID())"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        d.set(0.4, forKey: FeelSettings.volumeKey)
        #expect(FeelSettings.effectiveVolume(in: d) == 0)
        #expect(abs(FeelSettings.volume(in: d) - 0.4) < 1e-6 && d.double(forKey: FeelSettings.volumeKey) == 0.4)
    }
}
