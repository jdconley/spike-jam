# Thumb Controls and Slow Time Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Play every rally touch with two thumbs (hold, push, let go on the ring) from a camera behind your team, with slow time to decide and slow-motion celebrations for big plays.

**Architecture:** A device-independent layer (`ActionPad`) takes thumb down / direction / up from the touch screen or a gamepad and makes SpikeCore actions; directions map to zones and hitters in SpikeCore (`AimPad`). Slow time lives in the shared state: `GameState.step` counts real 60 Hz steps, `tick` stays the play tick the rules read, and `SlowTime` decides when a play tick is due. Big plays are SpikeCore events carrying random bits, and the app turns them into words, effects and camera moves.

**Tech Stack:** Swift 6, RealityKit, SwiftUI, GameController, XCTest / Swift Testing as each package uses now.

**Spec:** `docs/superpowers/specs/2026-11-30-thumb-controls-slow-time-design.md` (read it first; its tables are the source for every value not repeated here)

## Global Constraints

- No persistent buttons, no drawn joystick without a thumb down, nothing along the bottom during a rally but the faint corner hints.
- No dependencies. SpikeCore and SpikeNet build and test on Linux. SpikeCore stays deterministic: no `Date`, no wall clock, no hash-ordered iteration.
- With no humans, the same seed plays the same plays and scores as on `main` today.
- `s.rng` is never consumed by anything the app only shows (auto-aim, effects): those use their own `SeededRNG`.
- Timing windows stay PERFECT 60 ms, GOOD 130 ms, EARLY/LATE 250 ms, grace 100 ms, all in real time.
- `Wire.version`: 3 in build 1, 4 in build 2, 5 in build 3.
- Kid-safe words and pictures only. Sound and art original or synthesized.
- Keep private infrastructure, emails and secrets out of the repo.
- Each task ends with its package's tests green (`swift test --package-path Packages/SpikeCore -c release -Xswiftc -enable-testing`, the same for SpikeNet, `swift test --package-path Packages/SpikeArt`, and the app's `xcodebuild test`), then a commit.

## Review Focus

1. Thumb kept down from one touch into the next (block hold into a dig, set hold into a hit): it never fires by itself, and its release acts on the new window only. Pinned in Task 3.
2. Both thumbs down, lifted in either order, or a system gesture cancelling one: exactly one action per window, and a cancel sends nothing. Pinned in Task 3.
3. The away side: every direction means the same on screen for a guest playing away as for home. Pinned in Tasks 1 and 2.
4. The fastest quick (Stupid Fast, Easy): the jump and the swing still need real-time timing, and the match never stalls longer than the extra second. Pinned in Task 5.
5. Pausing, backgrounding, a rejoin or a rewind in the middle of slow time: the match comes back at the right rate with no jump. Pinned in Tasks 5 and 6.

---

## Build 1: camera and thumbs

### Task 1: Shots, tool, dump and the direction maps (SpikeCore + wire)

**Files:**
- Create: `Packages/SpikeCore/Sources/SpikeCore/Input/AimPad.swift`, `.../Input/AutoAim.swift`
- Modify: `.../Input/PlayerInput.swift`, `.../Input/HumanTouch.swift`, `.../Input/SimHuman.swift`, `.../Sim/Rally.swift`, `.../Sim/GameState.swift`, `.../Sim/MatchStats.swift`, `.../Settings/Tuning.swift`, `Packages/SpikeNet/Sources/SpikeNet/{BinaryCoder,WireValues,Messages,Placement}.swift`, `spikesim/main.swift`
- Test: `SpikeCoreTests/AimPadTests.swift`, `ShotTests.swift`; existing Timing, Ownership, Replay and SpikeNet message tests

**Interfaces — Produces:**
```swift
public enum Shot: UInt8, Codable, Sendable { case power, tip, roll, tool }
// InputAction: release gains the shot; the dump is its own strike of a set contact.
case release(contact: ContactID, aim: Vec2?, shot: Shot)   // on a serve, any shot but .power is a float
case dump(contact: ContactID, aim: Vec2?)
public enum PadDirection: UInt8, Codable, CaseIterable, Sendable {  // clockwise from up, as seen from behind your team
    case up, upRight, right, downRight, down, downLeft, left, upLeft }
public enum PadThumb: UInt8, Codable, Sendable { case power, soft }
public struct PadAim: Equatable, Sendable { public var spot: Vec2; public var shot: Shot }   // world spot
public enum AimPad {
    /// Serve, attack or dump; nil direction gives nil (use AutoAim).
    public static func aim(_ kind: TouchKind, _ thumb: PadThumb, _ d: PadDirection?, side: TeamSide, _ s: GameState) -> PadAim?
    /// Every zone a thumb can light for this touch, for drawing.
    public static func zones(_ kind: TouchKind, _ thumb: PadThumb, side: TeamSide, _ s: GameState) -> [(PadDirection, PadAim)]
    public static func hitters(_ s: GameState, team: TeamSide) -> [PadDirection: AthleteID]      // the set map
    public static func reads(_ s: GameState, against team: TeamSide) -> [PadDirection: AthleteID] // the block map, mirrored
    public static func pick(_ d: PadDirection, _ map: [PadDirection: AthleteID]) -> AthleteID?   // nearest live by angle
    public static func canDump(_ s: GameState, contact: ContactID) -> Bool
}
public enum AutoAim {  // fixed per contact: its own RNG from the match seed and the contact number
    public static func aim(_ c: ContactID, _ kind: TouchKind, _ thumb: PadThumb, _ s: GameState) -> PadAim?
    public static func hitter(_ c: ContactID, _ s: GameState) -> AthleteID?   // never a dump
}
```
`Tuning.floatTap` and the float's second-tap rule go away: a serve is `press` (toss) then one `release`, and its shot decides float or jump.

- [ ] Tests: `up` on a power attack is deep middle of the opponent's court and `upLeft` is screen-left for **both** home and away; every soft attack `down*` is `.tool`; soft up-diagonals are `.roll`, sideways `.tip`; every zone lies on the opponent's court and all power zones together come within 2.6 m of every court point; the set map for a full front row is left/up/right and pipe at `down`; a slide and an opposite get different directions; `pick` falls to the nearest live hitter; `reads` puts their outside on the right; `canDump` is false for a back-row setter, a pass under 0.35 and a bail-out setter.
- [ ] Tests: `AutoAim` gives the same answer every time for a contact, differs across contacts, never changes `s.rng`, and never dumps.
- [ ] Tests: a float comes from a soft release and a jump serve from a power one; a tool against a lined-up block that is up can end `.tool`, `.soft` or `.stuff`; PERFECT tool point rate against two lined-up blockers is above PERFECT power into the same block, and at most equal to PERFECT power into the biggest open zone; PERFECT jump vs PERFECT tool scores 40–60%; with no block up (nobody jumped, or the human's jump was MISS/WAY EARLY/WAY LATE) a tool scores under 25%; a human dump goes to its aim, is graded, and counts in the stats.
- [ ] Implement. A tool extends `Rally.block`; it never bypasses it. AI shot choice and bot-only matches are unchanged (a fixed-seed regression test compares 20 bot matches' scores with values recorded from `main` before the change).
- [ ] `SimHuman` uses every shot, the dump and both serves; `spikesim` rate bands still hold; the wire round-trips the new actions; `Wire.version = 3`. Commit.

### Task 2: The camera behind your team (App)

**Files:** Modify `App/Scene/CameraDirector.swift`, `App/HUD/HUDLayout.swift` (bands) · Test: `AppTests/CameraDirectorTests.swift`

**Interfaces — Produces:** `CameraDirector.behindShot(_ s: GameState, local: TeamSide, focus: SIMD3<Float>?) -> CameraShot`; `Kind` keeps `serve, receive, huddle, dispute, killFinish, wide` and gains `behind`.

- [ ] Tests, for home and away, at SE (667×375) and 17 Pro (874×402): through a recorded rally with a human, every state with a human plays `serve`, `receive`, `behind` (or the finish); in each, `up` on screen is toward the net and beyond (projected depth axis within 20° of vertical, lateral axis within 20° of horizontal, not mirrored); the whole opponent court and the local six are in view, above the thumbs' corner hints band where the opponent court is concerned; consecutive shots never turn the view more than 15°; `-demo autoplay` still gets `wide` and `swoop`.
- [ ] Implement; serve and receive shots become the same family as `behind` so nothing flips. Commit with `docs/art/behind-camera.png`.

### Task 3: The action pad and thumb sticks (App)

**Files:**
- Create: `App/Input/ActionPad.swift` (device-independent), `App/Input/ThumbSticks.swift` (touches to pad calls)
- Rewrite: `App/Input/ControllerInput.swift`, `App/Input/DemoFinger.swift` (rename `DemoThumbs`)
- Delete: `App/Input/TouchTranslator.swift`, `SetCompass.swift`, and `FloorPicker` if nothing else uses it
- Modify: `App/Loop/GameLoop.swift`, `App/Screens/MatchView.swift`
- Test: `AppTests/ActionPadTests.swift`, `ThumbSticksTests.swift`, `ControllerInputTests.swift` (replace `TouchTranslatorTests`)

**Interfaces — Consumes:** Task 1. **Produces:**
```swift
@MainActor final class ActionPad {
    init(human: HumanID, ownership: HumanOwnership, send: @escaping (InputAction, Double) -> Void)
    func down(_ t: PadThumb, at time: Double)
    func push(_ t: PadThumb, _ d: PadDirection?, at time: Double)
    func up(_ t: PadThumb, at time: Double)
    func cancel(_ t: PadThumb)
    func update(_ s: GameState, now: Double)
    var choice: Choice? { get }   // what is lit now
    struct Choice: Equatable { var contact: ContactID; var kind: TouchKind; var thumb: PadThumb?
        var aim: PadAim?; var hitter: AthleteID?; var dump: Bool; var pushed: Bool }
    var onDirection: (() -> Void)?   // the haptic tick
}
```
Constants: early-release line 0.250 s, lift lock 0.050 s, dead zone 14 pt, hysteresis 8°.

- [ ] Tests for every row of the spec's touch table and every bullet under "The stick" and "Every touch", driven through `ActionPad` with a real `GameState`: each asserts the exact `InputAction`s and times sent. Include: early release sends nothing and a second press works; a serve tossed with one thumb and struck with the other uses the striking thumb's kind; only a fresh press tosses; pass press inside 250 ms is timed on down, an earlier press on its release; a block release before its window keeps the read and doesn't jump; a soft set when `canDump` is false sends `setTo` the auto hitter; no push sends the `AutoAim` choice; Review Focus 1 and 2.
- [ ] Tests for `ThumbSticks`: half-screen split, swap setting, floating center, dead zone, hysteresis, lift lock, HUD rects excluded, a third finger ignored.
- [ ] Tests: the same scripted press/push/release through `ControllerInput` (RT or A, LT or X, stick or d-pad) and through `ThumbSticks` sends the same actions. Huddle pad controls unchanged.
- [ ] Implement. `-demo assist` plays through `ThumbSticks`. Commit.

### Task 4: What you see, settings and docs (App)

**Files:** Modify `App/Scene/AimGlow.swift`, `AimGlowView.swift`, `App/HUD/{HUDModel,HUDView,HUDLayout}.swift`, `App/Feel/{FeelSettings,Haptics}.swift`, `App/Screens/SettingsSheet.swift`, `README.md`, `docs/superpowers/specs/2026-11-26-spike-jam-design.md` (point §4.2–4.4 at the new spec) · Create `App/HUD/ThumbOverlay.swift` · Test: `AimGlowTests`, `HUDModelTests`

**Interfaces — Consumes:** `ActionPad.choice`, `AimPad.zones`, `AimPad.hitters`.

- [ ] Tests: the lit zone is exactly where the sent aim lands; all other zones are faint; TOOL glows the blockers and no floor zone; the set's lit lane is the hitter sent; corner hints read KILL/TIP, SET/DUMP, JUMP/FLOAT per window, TOOL while pointing down, never show outside your window, and stop after 5 GOOD-or-better uses of that touch; DUMP is hidden when `canDump` is false; prompts are AIM! SET! PASS! BLOCK! SERVE!; set labels are not tap targets.
- [ ] Implement the thumb ring (20%), zones, hints, "Swap thumbs" setting (`controls.swapThumbs`). Update the README's controls. Remove every mention of tapping players or the court in a rally.
- [ ] Watch `-demo assist` on iPhone SE and 17 Pro simulators for a full rally each; screenshots `docs/art/{thumb-hit,thumb-set,thumb-tool}.png`. Commit. **Ship build 1.**

## Build 2: decision time

### Task 5: SlowTime in SpikeCore

**Files:** Create `.../Sim/SlowTime.swift` · Modify `Step.swift`, `GameState.swift` (+coding), `PlayerInput.swift`, `HumanTouch.swift`, `Ownership.swift`, `Rally.swift`, `TimingJudge` callers, `MatchSettings.swift`, `SimHuman.swift`, `Replay.swift` · Test: `SlowTimeTests.swift`

**Interfaces — Produces:**
```swift
public struct SlowTime: Codable, Equatable, Sendable {
    public mutating func slow(fromTick: Int, toTick: Int, extraSteps: Int)   // replaces an overlapping span's remainder
    public func realStep(ofTick t: Int) -> Int        // when play tick t is (or was) taken
    public func playTime(atStep step: Double) -> Double  // seconds, for drawing
    public func rate(atStep step: Double) -> Double
}
// GameState: var step: Int (real steps), var slow: SlowTime; `tick` stays the play tick.
// PlayerInput.tick and offset are real steps. GameEvent.window's contactTick becomes `contactStep` (real).
// OwnedWindow and Placement use contactStep.
extension Difficulty { public var decisionSeconds: Double }  // easy 1.0, medium 0.5, hard 0
extension Tuning { static let fullSpeedTail: Double = 0.3 }
```
All integer math; a span's extra steps are spread by a fixed ease-in, ease-out table.

- [ ] Tests: the spec's "Testing" SpikeCore bullets; a flight's real length is its play length plus exactly `decisionSeconds`, ±1 step, for every touch kind and tempo; the tail is at full speed (half of what's left when under 0.6 s); serves add none; the block window slows their set; a soft block's new flight gets its own; two humans' overlapping windows never add more than one extra per flight; a press 100 ms real before contact grades the same at all three levels, including a block on a Stupid Fast `one` at Easy (Review Focus 4); encode/decode/replay in mid-slow resumes identically (Review Focus 5); 20 bot matches equal the recorded scores with `step == tick` throughout.
- [ ] Implement; commit.

### Task 6: SpikeNet on real steps

**Files:** Modify `ServerLoop`, `PredictingClientLoop`, `Snapshot`, `Placement`, `Smoother`, `BinaryCoder`, `Messages` · Test: existing suites plus `SlowTimeNetTests.swift`

- [ ] Tests: through `SimNetwork` at 80 ms RTT, 20 ms jitter and 2% loss, two humans on Easy finish a match in step (host and both guests' confirmed states equal), clock jumps no more often than on `main`, late touches within 150 ms real are graded as on time; a pause, a drop and a rejoin inside slow time all recover (Review Focus 5).
- [ ] Implement: the ring, snapshots, hints, rewind and stamps all use `step`. `Wire.version = 4`. Commit.

### Task 7: Drawing and feeling slow time (App)

**Files:** Modify `App/Loop/*`, `App/Scene/{Presentation,CourtScene,SceneMapping,CameraDirector}.swift`, `App/HUD/HUDModel.swift`, `App/Feel/Sounds.swift`, `App/Input/ActionPad.swift`, `App/Net/*` · Test: `PresentationTests`, `HUDModelTests`

- [ ] Tests: between any two display frames at 60 and 120 Hz the ball's drawn step is continuous through slow-in and slow-out (no jump over 1.5× the neighbours); the ring closes linearly in real time; `ActionPad` deadlines use real time; `Presentation`'s lag, buffer and catch-up are gone and events play on the live frame.
- [ ] Implement; the crowd and whoosh dip in pitch and level with the rate (respecting the sound groups). Watch an Easy and a Hard rally on the simulator. Commit. **Ship build 2.**

## Build 3: big plays

### Task 8: Big plays in SpikeCore

**Files:** Create `.../Rules/BigPlays.swift` · Modify `Rally.swift`, `Step.swift`, `GameState.swift` (+coding), `MatchSettings.swift`, SpikeNet coder · Test: `BigPlayTests.swift`

**Interfaces — Produces:**
```swift
public struct BigPlay: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case kill, bounce, tipKill, rollKill, toolKill, dumpKill, stuff, blockTouch, ace, campfireAce, dig, pancake, butter }
    public var kind: Kind; public var athlete: AthleteID; public var spot: Vec2
    public var bits: UInt32        // the app picks the word and the effect from these
    public var startStep: Int; public var steps: Int; public var returnSteps: Int
    public var confirmed: Bool     // false while it rests on a guessed touch: never started then
}
public enum BigPlayMode: String, Codable, Sendable, CaseIterable { case all, pointsOnly, off }
// MatchSettings.bigPlays: BigPlayMode = .off ; GameEvent.bigPlay(BigPlay) ; GameState.lastBigPlays for no-repeat and limits
// GameEvent.dime(AthleteID): a PERFECT or 0.99+ pass
```
Lengths in real steps: point-ending 108, dig 54, butter and block touch 42, plus 30 steps of return for mid-rally ones (at no more than 0.3 rate) before decision time starts.

- [ ] Tests: each kind fires on its spec condition and nothing else (table of constructed rallies); limits (one mid-rally per side per possession, three per rally, points always); `pointsOnly` and `off`; mid-rally play then return then decision time, in that order, then a full-speed tail; the bits come from the state's own sub-RNG, not `s.rng`; a guessed human touch never starts one; a correction removes it; bot matches with `off` equal the recorded scores.
- [ ] Implement; `Wire.version = 5`. Commit.

### Task 9: Words, effects, cameras, sound (App + SpikeArt)

**Files:** Create `App/Scene/BigPlays/{BigPlayDirector,BigPlayWords,BigPlayEffects}.swift` and one file per effect pool in that folder; modify `CameraDirector`, `HUDModel`/`HUDView` (banner), `Sounds`, `Haptics`, `SettingsSheet`, `StartScreen`, `PlayTogetherScreen`, `MatchView` · Test: `BigPlayTests.swift` in `AppTests`

**Interfaces — Consumes:** Task 8. **Produces:** `BigPlayWords.word(_ p: BigPlay) -> String`, `BigPlayEffects.pick(_ p: BigPlay, last: EffectID?) -> EffectID`, `protocol BigPlayEffect { static var movesCamera: Bool { get }; func start(_ p: BigPlay, in scene: CourtScene); func frame(_ u: Double); func end() }`.

- [ ] Tests: the word and effect pools equal the spec's two tables; the same `BigPlay` gives the same word and effect on two phones; no immediate repeats; CAMPFIRE! always shows the campfire and PANCAKE! the pancake; Reduce Motion picks only effects that don't move the camera; every effect removes everything it added by `end`, and ends before control returns; the ball is never hidden; the camera is back at `behind` before the next window is live; banners wait for the host's confirmation on two phones; DIME! is a flash with no slow motion.
- [ ] Implement every effect in the spec's table, with unlit toon materials and pooled entities (no allocation per frame). Keep 60 fps on the simulator with any effect running.
- [ ] Setting "Big-play slow-mo" (All, Points only, Off; `match.bigPlays`, default All) on the settings sheet, used for solo and as the host's choice. `-demo autoplay` uses points only; a `-bigplay <kind> [effect]` launch flag triggers one for screenshots (README).
- [ ] Screenshot every effect (`docs/art/bigplays/*.png`) and record one clip per pool; look at each. Commit. **Ship build 3.**

## Shipping a build

Branch → PR → CI green → squash merge → watch the TestFlight job → confirm "beta app review: submitted" for Family and Friends (resubmit by hand if it says another build is in review). Never ask JD to merge.
