# Radial Huddle Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The huddle happens on the court: tap one of your players and a ring of round buttons (ME, BALL, their plays) opens around them; one tap picks. No persistent buttons anywhere, a translucent timing ring, tags only on your own six in the huddle.

**Architecture:**
- `HUDModel` keeps deriving everything from the match each frame. Its `HuddleModel` changes shape: your six players with their screen spots and tags, the open ring (`RadialRing`) with its slices, a play preview, the controller highlight, the countdown and READY. Every tap goes through `HUDModel` methods that send only `pick`, `call` and `ready`.
- A new SwiftUI `HuddleOverlay` draws the tags, the ME ring on the floor, the radial ring at the player's projected screen point, the countdown bar and the READY pill. It exists only during the huddle, so rally touches still go straight to the court view.
- `CameraDirector` gets a `.huddle` shot: high three-quarter over your own half.
- `SwitchStrip`, `HuddleView`, the strip model, `tapStrip` and the controller's shoulder-button switching go away. SpikeCore keeps `Huddle.switchTo`; the UI never sends it.

**Tech Stack:** Swift 6, SwiftUI, RealityKit (non-AR `ARView`), GameController, Swift Testing, SpikeCore.

**Spec:** `docs/superpowers/specs/2026-11-28-radial-huddle-design.md` (changes §4.1 and §4.3 of `2026-11-26-spike-jam-design.md`).

**Depends on:** plans 1–6 and playtest 5 (#15) merged.

## Global Constraints

- No wire changes: the huddle sends `pick`, `call` and `ready` only. Nothing sends `switchTo` from touch or controller.
- Nothing sits along the bottom of the screen, ever. During a rally: score, quit X, prompt line only.
- Huddle-only: the countdown bar (≥10 s, `Tuning.huddleSeconds`) along the top edge and a READY pill in the top bar beside the score.
- Timing ring for every touch: stroke ≈35% opacity, inner disc ≈20%; keep the closing motion and grade colors; never the boldest thing on screen. The aim reticle gets the same treatment.
- Tags: your own six only, only in the huddle, "#7 · 4" (attackers) or "#7" (no plays). Opponents never get tags.
- Ring: ME, BALL and the player's plays from `PlayBook.calls(for:frontRow:system:)` for their role and row (the huddle has no pass yet, so `liveCalls` doesn't apply until the set). The current pick or play wears a check.
- Two humans on a team: a teammate's pick shows their nickname badge and ME is locked for that player.
- Controller: left stick moves a highlight between players, A opens the ring; with the ring open the stick picks a slice, A confirms, B closes; Y toggles follow-the-ball; Start (menu button) is READY. All of it huddle-only.
- CI: don't touch `runs-on: xcode-27` or the SDK guard.

## Review Focus

1. **A ring opened on a player near the screen edge** (a back-row player low on screen, a pin at the side) must keep every button fully on screen and below the top bar. Tested in Task 2 (`ringStaysOnScreen`).
2. **The huddle ending while a ring is open** (the countdown runs out, the other phone taps READY): the ring, tags and READY go with it and the next rally takes touches on the court. Tested in Task 1 (`huddleEndsClosesRing`).
3. **A teammate takes the player whose ring you have open**: ME turns locked under your finger and tapping it sends nothing. Tested in Task 1 (`teammateLocksMe`).
4. **The libero, and a back-row middle whom the libero replaced**: the ring shows only ME and BALL for the libero, and the tags follow who's on court. Tested in Task 1 (`ringContentsPerRoleAndRow`).
5. **Controller A pressed during a rally**: still the touch it always was, never a pick; Y and the shoulders do nothing mid-rally. Tested in Task 4 (`controllerHuddleOnly`).

---

### Task 1: The radial huddle model

**Files:**
- Modify: `App/HUD/HUDModel.swift` (the strip and `HuddleModel`; tags)
- Test: `AppTests/HUDModelTests.swift`

**Interfaces:**
- Produces:
  - `HUDModel.HuddleModel { players: [Player], ring: RadialRing?, preview: PlayPreview?, highlight: AthleteID?, ballPicked: Bool, fraction: Double, ready: Bool, serving: Bool, meaning: String? }`
  - `HUDModel.HuddleModel.Player { id: AthleteID, number: Int, tag: String, head: CGPoint, floor: CGPoint, call: PlayCall?, me: Bool, takenBy: String? }` — `takenBy` is a teammate's nickname ("TEAMMATE" when unknown).
  - `HUDModel.RadialRing { athlete: AthleteID, center: CGPoint, slices: [Slice] }`; `HUDModel.Slice { kind: SliceKind, label: String, checked: Bool, locked: Bool, offset: CGPoint }`; `enum SliceKind: Hashable { case me, ball, play(PlayCall) }`
  - `static func slices(for id: AthleteID, _ s: GameState, human: HumanID, pick: Pick, call: PlayCall?) -> [Slice]` (offsets zero; Task 2 lays them out)
  - `func tapCourt(at p: CGPoint)` — opens the ring on the nearest own player within 60 pt of their body, moves it to another player, or closes it.
  - `func choose(_ k: SliceKind)` — ME sends `.pick(.athlete(id))` (nothing if locked), BALL `.pick(.ball)`, a play `.call(id, c)`; the ring closes.
  - `func preview(_ k: SliceKind?)`, `func explain(_ k: SliceKind)` (meaning for 3 s), `func tapReady()`
  - `var nickname: (HumanID) -> String?` (set by the match host)
  - `PlayPreview { from: CGPoint, to: CGPoint, set: CGPoint }` — approach start (`PlayBook.approachStart`) to the set's floor spot, and the set spot (`PlayBook.setPoint`), on screen.
- Removes: `StripChip`, `strip`, `tapStrip`, `tapPick`, `tapCall`, `showMeaning`, `static func strip`, `tags` (drawn tags move to the huddle's players).

- [ ] **Step 1: Write the failing tests** in `HUDModelTests`:
  - `ringContentsPerRoleAndRow`: in a huddle, a front-row OH's slices are `[.me, .play(.four), .play(.go), .play(.hut), .play(.thirtyTwo), .ball]` (ME at the top of the ring, BALL last); a back-row OH's plays are PIPE, BIC, A; a front-row middle's are 1, 31, BACK 1, SLIDE; a 5-1 front-row setter's is DUMP; the libero's slices are exactly `[.me, .ball]`. The current call is checked, BALL is checked while following the ball.
  - `pickMeAndBall`: `tapCourt` on a player's screen spot opens their ring; `choose(.me)` sends `[.pick(.athlete(id))]`, closes the ring, marks that player `me` and `ballPicked == false`; `choose(.ball)` from another ring sends `.pick(.ball)` and no player is `me`. `choose(.play(.go))` sends `.call(id, .go)` and the tag reads "#n · GO". `tapCourt` far from everyone closes the ring.
  - `teammateLocksMe`: two home humans; the other picked the outside; that player's `takenBy` is the resolver's nickname, the ME slice is `locked`, `choose(.me)` sends nothing; plays can still be called.
  - `noSwitchFromTheUI`: through a huddle (open, pick, call, ball, ready) and a rally, `sink.actions` never contains a `.switchTo`.
  - `huddleEndsClosesRing`: open a ring, the phase moves to `.preServe`: `huddle == nil`, and reopening the huddle starts with no ring.
  - `tagsOnlyOwnSixInHuddle`: in a huddle six players with tags "#n · CALL" or "#n"; in autoplay (nobody playing) and during a rally no tags at all.
  - Delete `stripMatchesRotation` and `huddleCyclesCalls`; `tagsForAllTwelve` becomes part of `tagsOnlyOwnSixInHuddle`.
- [ ] **Step 2: Run them and see them fail** — `xcodebuild test -project SpikeJam.xcodeproj -scheme SpikeJam -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:SpikeJamTests/HUDModelTests` fails to compile (no `slices`, `choose`).
- [ ] **Step 3: Implement** in `HUDModel.swift`. The pending pick/call trick stays (taps the state doesn't show yet win). Player screen spots come from the drawn motion (`head` 0.5 m over their height, `floor` at 0).
- [ ] **Step 4: Run them and see them pass.**
- [ ] **Step 5: Commit** "HUD model: radial huddle ring, no strip, own tags only".

### Task 2: Ring geometry that stays on screen

**Files:**
- Create: `App/HUD/RadialLayout.swift`
- Test: `AppTests/HUDModelTests.swift`

**Interfaces:**
- Produces: `enum RadialLayout { static let button: CGFloat = 58; static func offsets(count: Int, center: CGPoint, bounds: CGRect, radius: CGFloat = 78) -> [CGPoint] }` — offsets from `center`. A full circle when it fits; near an edge, an arc that opens away from it (the arc's middle points to the screen center), with the radius growing so buttons don't overlap; finally clamped so every button sits inside `bounds`.
- `HUDModel` fills `Slice.offset` with it, `bounds` = the layout's safe area below the top band.

- [ ] **Step 1: Write the failing test** `ringStaysOnScreen`: for both `phoneLayouts`, for counts 2…6, centers on a 9×5 grid over the screen including the corners: every `center + offset` is inside the bounds inset by `button / 2`, and any two buttons are ≥ `button` apart.
- [ ] **Step 2: Run it and see it fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run it and see it pass.**
- [ ] **Step 5: Commit** "Radial layout: keep the ring on screen".

### Task 3: The huddle camera

**Files:**
- Modify: `App/Scene/CameraDirector.swift` (`Kind.huddle`, `huddleShot(local:)`, `pick` for `.huddle` with a local side; eases at rate 2.4)
- Test: `AppTests/CameraDirectorTests.swift`

- [ ] **Step 1: Write the failing test** `huddleShotShowsYourSix`: for both sides and both phone layouts, in a huddle every own on-court player's feet and head (height + 0.5) project inside the view, below `HUDLayout.topBand + 8` and above the bottom edge minus 8; the net is in the upper half. With nobody playing, the huddle phase stays `.wide`.
- [ ] **Step 2: Run it and see it fail.**
- [ ] **Step 3: Implement** — position behind and to the near side of your back line, high (≈11 m), looking at the middle of your half; `fitting` your half's corners and the six with `top` under the top band.
- [ ] **Step 4: Run it and see it pass.**
- [ ] **Step 5: Commit** "Camera: the huddle looks down over your half".

### Task 4: Views, controller and wiring

**Files:**
- Create: `App/HUD/HuddleOverlay.swift`
- Delete: `App/HUD/SwitchStrip.swift`, `App/HUD/HuddleView.swift`
- Modify: `App/HUD/HUDView.swift` (translucent ring and reticle, no tags, preview drawing, ball icon by the score), `App/HUD/HUDLayout.swift` (no `stripRect`; `readyRect`, `countdownRect`; `aimBands` bottom at the bottom edge), `App/Screens/MatchView.swift`, `App/Input/ControllerInput.swift`, `App/Input/TouchTranslator.swift` (comments), `App/Net/NetMatch.swift` (`nickname(for:)`)
- Test: `AppTests/HUDModelTests.swift`, `AppTests/TouchTranslatorTests.swift`, `AppTests/CameraDirectorTests.swift`

**Interfaces:**
- `HUDModel` controller entry points: `func controllerStick(_ v: CGPoint)` (a flick past 0.6 moves the highlight to the nearest player in that direction, or with the ring open selects the slice in that direction and previews it), `func controllerA()`, `func controllerB()`, `func controllerY()`, `func controllerStart()`. Each returns `Bool`, true when the huddle used it.
- `ControllerInput(translator:, hud: HUDModel)`: during the huddle the pad goes to the HUD; otherwise A and the stick are the finger as before; no shoulder switching.
- `NetMatch.nickname(for: HumanID) -> String?` — host: the guest with that human; guest: the only other phone on its team in the room.

- [ ] **Step 1: Write the failing tests:**
  - `controllerHuddleOnly` (HUDModelTests): in a huddle, stick right then A opens a ring; stick toward a slice and A sends that slice's action; B closes; Y toggles `.pick(.ball)` ↔ the highlighted player; Start sends `.ready`. In a rally each returns false and sends nothing.
  - `excludedRectsIgnored` (TouchTranslatorTests) uses the READY pill and menu rects instead of the strip.
  - CameraDirector aim tests bound the court by the view's bottom edge instead of `stripRect`.
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement.** The overlay: a full-screen clear layer taking taps (`tapCourt`), tags as small pills over heads, the ME badge and a glowing floor ellipse under the picked player, a teammate's nickname badge, the ring's round buttons (label large, a route glyph under it, a check on the current one, locked ME dimmed with a lock) springing open, press-and-hold showing the meaning and the preview. The countdown is a thin bar on the top edge; READY a gold pill left of the score. Canvas ring: stroke `white.opacity(0.35)` 2.5 pt (perfect: green 0.6, 3.5 pt), disc 0.2; reticle the same.
- [ ] **Step 4: Run the whole app test suite and see it pass.**
- [ ] **Step 5: Commit** "Huddle on the court: radial ring overlay, translucent ring, no strip".

### Task 5: The black pill, screenshots, ship

- [ ] **Step 1:** Run `-demo solo` on an iPhone 17 Pro simulator; find what draws the black pill at the left edge in `docs/art/serve-ring.png` and remove it.
  Found: nothing in the app. It is the 17 Pro's Dynamic Island (37×126 pt, centered on the landscape edge, 14 pt in). `xcrun simctl io screenshot` sometimes bakes the display cutout into a frame while the Metal court view renders (a few frames in every burst taken during a match have it, on whichever side the island is; never on the start screen); with `--mask=alpha` that region is masked in every frame. On a phone it is the hardware island. The new screenshots are checked to be free of it.
- [ ] **Step 2:** Screenshots to `docs/art/`: `huddle.png`, `huddle-ring.png` (ring open), `serve-ring.png`, `hud-solo.png` (a rally with the translucent ring). Check by eye: nothing along the bottom edge, no black pill.
- [ ] **Step 3:** `swift test -c release -Xswiftc -enable-testing` in touched packages; the app build and tests.
- [ ] **Step 4:** PR, green CI, squash-merge, follow the TestFlight job.
