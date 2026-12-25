# Spike Jam

An arcade indoor volleyball game for iPhone, Apple TV, iPad and Mac. It's fast and loud, with real rotations and real play calls, players who catch fire, and live multiplayer with friends. Pick a men's or a women's game.

Made by Conley Chaos LLC. Open source under the MIT license.

- Design: [docs/superpowers/specs/2026-11-26-spike-jam-design.md](docs/superpowers/specs/2026-11-26-spike-jam-design.md)
- Plans: [docs/superpowers/plans/](docs/superpowers/plans/)
- `App/` is the iPhone app (the `SpikeJam` target): the game loop, court scene, camera, touch input, HUD and huddle. `AppTests/` tests it.
- `Packages/SpikeCore` is the shared game core: rules, rotation, AI, input and the fixed-step simulation. It builds for Apple platforms and Linux.
- `Packages/SpikeArt` is the cel-shaded athletes, animation, match ball and arena (RealityKit).
- `Packages/SpikeNet` is the network protocol, the host's server loop and the guests' prediction. It builds for Apple platforms and Linux. `App/Net/` puts it on the local Wi-Fi (Bonjour and UDP) for "Play together".

## Playing

### The story

A new player starts alone in an old gym at 10:47 PM, with a mop, and one swing turns the lights on. From there it's eight
chapters with Coach Birdie, Pip and the Flamingos, told on the court itself, up to the Jam against Sloane and Mint Condition:

| Chapter | You play | You learn |
|---|---|---|
| 1 Walk-On, 2 Heat Check, 3 Night Game | Arcade | Timing, then combos, then a rival |
| 4 The Serve, 5 The Aim, 6 The Arsenal | Skills Camp drills | The right thumb, the left thumb, then both |
| 7 First Start, 8 The Jam | Classic | All of it, in a match |

Winning chapter 3 unlocks Classic and Skills Camp. Each chapter has goals to check off and a banner to hang from the clubhouse
roof; losing one makes it easier the next time. Your number, look and game (men's or women's) come from the locker, and you wear
them everywhere. Free Play and Play Together are always open. Settings can start the story over, or unlock Classic now. Anyone who
played before the story came along has Classic already.

The App Store's rating question comes up only back in the clubhouse after winning chapter 3, the Jam, or eight free-play matches:
once a version at most, and never twice in 60 days.

![The first swing](docs/art/story-swing.png)
![The clubhouse](docs/art/story-clubhouse.png)

### Arcade

In **Free Play**, pick a men's or women's game and hit **Play Arcade**. First to five wins. Tap anywhere to toss the ball, then tap again when the ring turns green. If you wait, your team tosses for you. Use the same tap to save, set up, spike and block. Your team chooses the aim and gets into position between points.

Tap as the rings meet to earn a Perfect. Chain Good and Perfect touches to build a combo and hear the pitch rise. Eight in a row set your team on fire: their swings fly faster and get stuffed less, and it lasts until you mistime one. Tapping nonstop won't get you there, as each of those taps is judged when it lands. The results screen shows your longest combo, your Perfect count and the best combo to beat.

### Classic

Play a full match with two thumbs. Tap or hold anywhere on each half of the screen. The left thumb aims and the right thumb chooses the shot. Release the right thumb as the ring closes. You can swap sides in Settings.

| Touch | Left thumb | Right thumb |
|---|---|---|
| Serve | Aim at a zone | Press to toss. Hold straight for topspin, push sideways for curve or down for float. Release to strike. |
| Pass or dig | Tap on the ring | Tap on the ring |
| Set | Push toward a hitter | Tap to set or push down to dump when eligible |
| Attack | Aim at a zone | Hold straight to spike, up for a power tip, down for a tip or sideways for a down ball |
| Block | Push toward the hitter you expect | Tap to jump |

Leave the left thumb off the screen to let your teammates choose the target. Between rallies, tap your players to pick who you control and call plays.

Time slows as the ball comes to you (not for a serve, which waits for you), so you can decide: by a second at Easy, half a second at Medium and
not at all at Hard. The last 0.3 seconds are at full speed, and the ring and the grades run on your own
time, so it never makes the timing easier. The edges of the screen darken a little while it's on.

Big plays nearly stop time: a kill, an ace or a stuff as it lands, and in the middle of a rally a great
dig, a butter set (PERFECT, and aimed) or a block touch. Each gets a word, a random effect and a camera,
the same on both phones, and it's all over and the camera back behind your team before your next touch.
"Big-play slow-mo" in the settings picks All, Points only or Off; with two phones the host's choice counts.
With Reduce Motion on the phone the camera stays where it is. A perfect pass flashes DIME!

A hard kill nobody touches, and every BOUNCE!, slams: the ball squashes flat on the floor, slow motion
lets go, and it rockets off out of sight.

![A crater, the ball squashed in it](docs/art/bigplays/bounce-squash.png)

On a gamepad, press A or the right trigger to time your touches. In Classic, use the left stick or D-pad to aim and the right stick to choose your shot. Menu calls a time-out (in Classic's huddle it's READY), and A plays on.

![Aiming a kill](docs/art/thumb-hit.png)
![Choosing a hitter for the set](docs/art/thumb-set.png)
![Tooling the block](docs/art/thumb-tool.png)

## Building

```sh
scripts/bootstrap.sh    # generates SpikeJam.xcodeproj from project.yml (installs XcodeGen if needed)
```

The app is `com.conleychaos.spikejam`, team `B222J9J7B8`, automatic signing. `scripts/make-icon.swift`
redraws the standard, dark and tinted app icons.

```sh
scripts/device.sh                  # build, install and launch on the paired iPhone (unlocked)
scripts/device.sh --demo assist    # launch arguments: -demo autoplay | solo | assist
```

Launch with `-freeplay -robot -seed 21` and choose Play Arcade to watch automated taps play a repeatable Arcade match through the touch controls.

`-story <where>` opens the story somewhere, with the chapters before it won: `prologue`, `locker`, `clubhouse`, or a chapter
(`walkOn`, `heatCheck`, `nightGame`, `theServe`, `theAim`, `theArsenal`, `firstStart`, `theJam`) for its match, with `.intro`,
`.outro`, `.win`, `.loss` or `.home` after it for its scenes, its results or the clubhouse once it's next. `-fresh` starts the
story over first, and `-robot` plays the matches and drills. They write over the story saved on that phone.

`-demo autoplay` plays bots against bots. `-demo solo` opens a Classic match. `-demo assist` plays a Classic match with automated touches. `-level easy`
(or `medium`, `hard`) and `-tempo fast` (or `faster`, `stupidFast`) pick a `-demo solo` or `assist` match's level
and speed: time slows most at Easy and not at all at Hard.
`-bigplay <kind> [effect]`, with `-demo assist`, shows a big play of that kind (`BigPlay.Kind`: `kill`, `stuff`,
`butter`...) with that effect (`EffectID`: `crater`, `gate`, `halo`...) from a real match, and `-hold <0...1>`
freezes it that far through the effect; `-loop` plays it again and again.
For art screenshots, `-cam px,py,pz,tx,ty,tz,fov` pins the match camera, `-settings` opens the
clubhouse with the settings sheet up, and `-seed <n>` starts `-demo autoplay` from match seed n
(seed 14 argues a call with the referee about 30 seconds in and ends on a yellow card).

Simulators, test runs and launches with `-demo` or `-cam` are silent; add `-sound` (`--sound` for
`scripts/device.sh`) to hear them. The saved volume doesn't change.

Two phones on two simulators (see `LaunchOptions` in `App/SpikeJamApp.swift`):

```sh
xcrun simctl launch <host>  com.conleychaos.spikejam -together host -auto -robot -port 47123
xcrun simctl launch <guest> com.conleychaos.spikejam -together join -auto -robot -port 47123
```

The host's level is the start screen's; `-start.difficulty easy` on the host picks another.

`-port` makes the guest connect over 127.0.0.1 after finding the host with Bonjour: the Mac's firewall
turns away UDP from one simulator app to another at the Mac's network address. Real phones don't need it.

## Website

[spikejam.com](https://spikejam.com) is in `site/`: hand-written HTML, CSS and JavaScript with no build step, served by a
small Cloudflare Worker that redirects `www` and answers the byte-range requests Safari needs for video. Each file
must stay under Cloudflare's 25 MiB limit. With `wrangler` signed in to the account that owns the domain:

```sh
wrangler dev --config site/wrangler.jsonc      # preview on localhost
wrangler deploy --config site/wrangler.jsonc   # publish
```

Changes under `site/` alone don't run the app's CI or send a TestFlight build, and merging them doesn't publish the site.

## TestFlight

```sh
scripts/testflight.sh --dry-run    # print the commands, run nothing
scripts/testflight.sh              # bootstrap, archive (Release), export and upload
```

The build number is the current time as `YYYYMMDDHHMM`, passed to `xcodebuild` (project files are not
edited). By default Xcode's signed-in account does the signing and upload. To use an App Store Connect
API key instead, export `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_PATH` (path to the `.p8`, kept
outside the repo). `ExportOptions.plist` selects `app-store-connect`, destination `upload`, team
`B222J9J7B8`, automatic signing. The Info.plist sets `ITSAppUsesNonExemptEncryption` to false, so
TestFlight asks no export compliance question.

Once a version is approved for the App Store, App Store Connect takes no more builds of it: raise `MARKETING_VERSION`
in `project.yml` first. The first build of a new version waits for a full beta app review before the external testers get it.

CI does this for you. `.github/workflows/ios.yml` builds the app unsigned on every pull request and
push to `main` and, once `Packages/SpikeCore` exists, runs its tests on macOS and in the official
`swift` Docker image on Linux. On each push to `main` it runs `scripts/testflight.sh` with an App Store
Connect API key (Admin role, so Xcode can manage signing and distribute builds). It needs the
repository secrets `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_P8` (the `.p8` file's contents); until
they exist the upload is skipped with a notice:

```sh
gh secret set ASC_KEY_ID --body "<key ID>"
gh secret set ASC_ISSUER_ID --body "<issuer ID from Users and Access, Integrations>"
gh secret set ASC_KEY_P8 < ~/.appstoreconnect/private_keys/AuthKey_<key ID>.p8
```

### Sending a build to testers

A push to `main` that changes the app (`App`, `Packages` or `project.yml`) uploads a build and
sends it to **Family and Friends** (the external group) as well as the internal testers. A push that
changes only scripts, docs or CI uploads for the internal testers only. Later builds of an approved
version usually clear beta app review in minutes. To pick another group or resend a build, run the
workflow by hand: Actions → iOS → Run workflow on `main` (or `gh workflow run ios.yml --ref main`).
Its inputs:

- `distribute` (default on): after the upload, run `scripts/distribute.swift` for that build. Off
  means upload only.
- `group` (default `Family and Friends`): the beta group, looked up by name.
- `build` (default empty): distribute this already-uploaded build number and skip the archive, e.g.
  a build uploaded from a Mac with `scripts/testflight.sh`
  (`gh workflow run ios.yml --ref main -f build=202611260600`).
- `revoke_ci_certs` (default off): before archiving, revoke every development certificate CI ever
  created (`scripts/certs.swift --revoke-api-created`). Each fresh runner's archive mints one, and the
  job revokes its own when it finishes. Certificates a Mac made through Xcode are named after its
  user and are left alone.

`scripts/distribute.swift` talks to the App Store Connect API with the same key (an ES256 JWT signed
with CryptoKit; neither the key nor the token is ever printed). It waits up to 30 minutes for the
build to finish processing, answers export compliance if it is still pending, sets "What to Test"
from the commit subjects since the group's previous build (CI, docs and chore commits are left out;
with no previous build, a short default), adds the build to the group and, for an external group,
submits it for beta app review when App Store Connect says the build is ready for one. The run's
summary shows the notes that went out.

Run it locally with the same three `ASC_*` variables as `testflight.sh`:

```sh
scripts/distribute.swift --dry-run                         # read only: notes and planned changes
scripts/distribute.swift --build 202611260600              # distribute that build to Family and Friends
scripts/distribute.swift --build 202611260600 --group "Family and Friends" --since 2026-11-20
```

External testing also needs the app's Test Information in App Store Connect (feedback email, beta app
description, review contact); if it's missing, the review submission fails with Apple's message in
the log.
