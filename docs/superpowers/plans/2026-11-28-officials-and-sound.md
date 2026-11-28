# Match officials and better sound

JD (playtest 5): "the scratching noise is kind of annoying. i think the ball noise is fine. and maybe
we need some sneaker squeaks like on a wood floor and a ref whistle between plays and for the serve.
also we need a ref in there up on a stand, and a down ref, and two line refs with flags. like a real
match. dressed in typical uniforms. and the refs should all do the real hand signals."

Everything here is presentation. SpikeCore and the wire don't change: each phone derives the
officials and the sounds from the `GameEvent`s and states it already draws, so two-phone play needs
nothing new.

## Sound (`App/Feel/Sounds.swift`)

**The scratching.** The looping crowd `bed` was 4 s of white noise averaged over 4 samples. A 4-tap
average at 44.1 kHz is still about 3 dB down only at ~5 kHz and has side lobes past 11 kHz, so the bed was
broadband hiss with a 1.3 Hz × 3.1 Hz wobble on it: a constant scratch under the match. The `crowd` swell
was the same noise, louder, and `net` (0.4 s) and `floor` were raw white noise bursts.

- [x] The bed becomes a very soft crowd hum: brown-ish noise through two one-pole low-passes at ~350 Hz,
  crossfaded into itself so it loops without a click.
- [x] The crowd swell becomes voices: a dozen "yeah" voices (sawtooth-like harmonic stacks shaped by an
  "ah" formant, gliding up and down) over low-passed noise.
- [x] `floor` and `net` lose their hiss: a low-passed slap on a thump for the floor, a low-passed
  mesh rustle for the net.
- [x] Ball hits (`hitSoft`, `hitHard`, `set`, `perfect`) are unchanged.
- [x] A test measures each buffer's high-frequency energy (first-difference over signal power),
  so nothing ambient can turn back into hiss.
- [x] **Sneaker squeaks** (revised after JD heard the first, synthesized ones: "they dont sound
  like real sneaker squeaks", "the quantity is also overwhelming"). Three real squeaks from a CC0
  gym recording (Freesound #71224, see `CREDITS.md`), trimmed to `App/Audio/squeak-{1,2,3}.caf`.
  The recording's squeaks hold a steady, wavering fundamental near 1.6–1.9 kHz with rough upper
  partials and a broadband friction noise under them; the synth was clean partials gliding up,
  which read as a chirp. `Squeaks` (pure) lets only the athlete this phone's human plays as
  squeak (each phone hears its own player), on the plant into a jump, a dive, a hard landing or a
  hard cut: at most two a possession, 0.8 s apart, under the ball's volume.
- [x] **Whistle.** A pea whistle at ~3 kHz with the pea's rattle as ~45 Hz AM and FM: a short blast
  on every `.point`, one authorizing each serve (from the officials' timeline), a long one at
  `.matchWon` (in place of that point's short one).
- [x] `.ambient` session kept.
- [x] **Settings** (JD: "make sure the sounds are individually configurable somewhere in settings").
  A gear in the start screen's corner opens a sheet: one switch per sound group (ball hits, referee
  whistle, sneaker squeaks, crowd, net and floor, and the coming argument scene's voices), each
  `@AppStorage("sound.<group>")` and on by default, a master volume and haptics. `Sounds` and
  `Haptics` read them live, so a change takes at once. Local to the phone.

## Officials

**Cast and places (FIVB Rules 22–28).** Same frame as SpikeCore: net on x = 0, home at −x, the
scorer's table at z = +7.6.

- First referee on a stand at the post opposite the scorer's table (z ≈ −6.05), eyes ~50 cm above
  the tape: the platform is `netHeight + 0.5 − eyeHeight`.
- Second referee on the floor at the other post, z ≈ +6.6, between the post and the scorer's table.
- Two line judges at the corners nearest each referee's right hand, 2 m out on the diagonal:
  (−10.41, −5.91) watching the home end line and the z = −4.5 sideline, (10.41, 5.91) watching the
  away end line and the z = +4.5 sideline. Each holds a 40 cm red-and-yellow checkered flag on a stick.
- Uniform (one place, `Palette.Official`): white polo, black trousers, black shoes; black-and-white
  lanyard and whistle on both referees; line judges dressed the same.

Camera check: every official stands outside the free-zone line of play and outside every gameplay
camera's line to the action (wide, serve, receive, swoop, kill finish, and a high three-quarter
huddle view). Worked through in `OfficialsTests`.

**Signals** (FIVB Official Hand Signals and Line Judge Flag Signals; USA Volleyball's chart):

| Rally ends with | First referee (after team to serve) | Line judges |
| --- | --- | --- |
| kill, ace, stuff block, ball nobody reached | ball in: arm and fingers at the floor, toward that court | in (flag down) if it lands within 1 m of their line |
| `.erred(_, _, .out)` serve or attack | ball out: forearms up, palms in | out (flag up) if it crossed their line |
| `.erred(.block, _, .tooled)`, `.erred(.receive/.dig, _, .shank)` | ball touched: brush the fingers over the raised palm | touched (flag up, palm on top) if it crossed their line |
| `.erred(.serve, _, .net)` | served ball into the net: indicate that side of the net | — |
| `.erred(.attack, _, .net)` | ball in on the hitter's side (it drops there) | — |
| `.erred(.set, _, .doubleContact)` | double contact: two fingers up | — |
| match won | the fault, then end of match: forearms crossed | as above |

- Order: whistle, first referee shows team to serve, then the fault; the second referee mirrors
  team to serve. A fault the second referee whistles (net touch, center line: the sim has none yet,
  but the mapping and poses are there) is shown by the second referee first, and the first referee
  then shows only team to serve.
- Serve: the first referee whistles and waves from the serving side toward the court once the
  line-ups form (`.preServe`), after the last signal, before the toss.
- Each signal is held ~1.1 s; then neutral. During the rally the first referee tracks the ball a
  little and bobs; the line judges crouch, hands on knees; the second referee watches.

## Tasks

1. [x] SpikeArt: `Palette.Official`, `OfficialLook`, `OfficialPose` and its specs, an official build
   of `PlayerRig` (trousers, polo collar, lanyard and whistle, fingers for the finger signals),
   `RefereeStand`, `LineFlag`. Tests: every official pose builds, grounded, finite.
2. [x] App, pure: `Officiating` (events and landing spots → calls → a timeline of actions per
   official) with tests; `Squeaks` with tests; new `Sounds.Cue` cases with tests.
3. [x] App, drawing: `OfficialsView` adds the officials to the court scene; `MatchView` feeds it and
   plays the new cues. Small, additive edits to `CourtScene`/`MatchView`.
4. [x] Simulator screenshots: `docs/art/officials.png`, `line-judge.png`, `ref-signal.png`.
5. [x] Local checks, PR, CI, merge, TestFlight.
