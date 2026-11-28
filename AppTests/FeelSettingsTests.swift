import Foundation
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
                                                         "sound.netFloor", "sound.argument"])
    }
}
