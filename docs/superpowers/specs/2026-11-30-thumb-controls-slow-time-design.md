# Thumb controls, a camera behind your team, and slow time

This replaces the rally gestures and camera in `2026-11-26-spike-jam-design.md` (§4.2, the read in
§4.3, and the camera and slow motion in §4.4). The huddle (`2026-11-28-radial-huddle-design.md`)
is unchanged: between rallies you still tap players.

Items marked **(my call)** were filled in by Claude. Everything else is JD's direction.

## Why

JD, playing on his phone, 2026-11-30: "tapping in the middle of the match on the players or in the
right direction is too difficult and obscures the view during the action." He wants to hold the
phone like a controller, to learn the controls without being taught, and to never move his hand
around the court in real time. The same controls have to port to a gamepad and, later, a console.

## Goals

- **One move for everything: hold, push to aim, let go on the ring.** A kid learns it once.
- **Thumbs stay in the bottom corners.** Nothing in a rally needs a tap on a player or a spot.
- **"Up" always means over the net.** The camera is behind your team whenever you have control.
- **You always see what you're about to do:** the chosen zone or hitter is clearly lit.
- **Time to decide.** Time slows as the ball comes to you, by up to 1 extra second on Easy and
  none on Hard.
- **Big plays feel like a celebration:** kills, great digs, butter sets, blocks and block touches.
- **A gamepad plays exactly the same way,** with no fake cursor.

## Non-goals

- Steering a player around the court. The AI still runs all movement.
- Aiming a pass. It still goes to the setter.
- AI hitters choosing to tool the block on purpose.
- Changing the huddle, the play catalog, the AI, or two-phone matchmaking.
- A console build. This only makes one easier.

## Anti-goals

- Persistent buttons, or a drawn joystick that sits there when no thumb is down.
- Slow motion so often that rallies drag.
- Slow motion that makes the timing itself easier. It buys thinking time, not a wider ring.
- Two phones that disagree about when time is slow.

## Approaches considered

**Controls**

1. **Two action thumbs (chosen, JD's idea).** Right is power, left is soft. Each thumb aims and
   times. One thumb is enough for any touch.
2. Left stick aims, right thumb has buttons. It's closest to a classic pad, but every touch needs
   both hands and the buttons have to be drawn.

**Camera**

1. **Behind your team for everything you control (chosen by JD).** One meaning for each direction.
2. Side view until you hit. It keeps the TV look, but directions flip between setting and hitting.

**Slow time**

1. Longer ball flights. It changes who reaches the ball, so the balance breaks.
2. Slow each phone's own clock. Two phones drift apart and grades go wrong.
3. **Slow the shared match (chosen, my call).** Both phones slow together, and the game's rules
   never notice.

## 1. Thumb controls

### The stick

- The screen is split down the middle: the **right half is power, the left half is soft**.
  A "Swap thumbs" setting mirrors it **(my call)**.
- A thumb can land anywhere in its half. Where it lands is the stick's center. A faint ring
  (about 20% opacity) appears under it and fades on release. The X and any other HUD button still
  take their own touches.
- Pushing past a small dead zone (about 14 pt) picks one of 8 directions. There's a light haptic
  tick when it changes. Directions have hysteresis so a thumb on a boundary doesn't flicker
  **(my call)**.
- Direction changes in the last 50 ms before the thumb lifts are ignored, so lifting a thumb never
  moves the aim **(my call)**.
- **No push is always a fine choice:** the AI picks a spot or hitter as the window opens, the way
  it does for its own players, and that choice is the one lit. It's decent, not the best, so aiming
  is worth learning. It stays put while you hold, unless it stops being possible **(my call)**.
- **Holding early is allowed.** A thumb already down when a touch's window opens counts as the
  hold for that touch. This is how you aim a quick before the set goes up. It replaces today's
  rule that a held finger never fires a new window. The exception is the serve: only a fresh press
  tosses.
- **Letting go much too early is safe** (more than 250 ms before the contact): nothing happens and
  you can press again **(my call)**. Nearer than that it's graded as today. Never letting go is a
  miss.
- **Switching thumbs is a fake.** If the second thumb goes down, the newest thumb's kind wins, and
  its release strikes. Going from kill to tip, or set to dump, is a real move.

### Every touch

| Touch | Right thumb (power) | Left thumb (soft) |
|---|---|---|
| Serve | Press tosses, push aims, let go on the ring: jump serve | The same: float serve |
| Pass, dig | Tap on the ring, either thumb | Same |
| Set | Push toward a hitter, let go on the ring | Dump: push to a spot, let go |
| Hit | Kill to the lit zone | Tip, roll or tool |
| Block | While they pass and set, push toward the hitter you expect; let go to jump | Same |

- **Serve:** letting go before the 250 ms line leaves the toss up, so press again and release on
  the ring. A toss never struck is WAY LATE, as now. The quick-tap float gesture goes away: a
  float is now the left thumb. The kind is the thumb that strikes it, not the one that tossed.
- **Pass and dig:** a press within 250 ms of the contact is timed as the thumb goes down. A press
  earlier than that, or a thumb already down when the window opened, is a hold, and its release is
  what counts. So both a tap and hold-and-let-go work **(my call)**.
- **Block:** the push sends the read, and can change until the jump. A quick tap with no push just
  jumps. A release before the block window opens keeps the read and doesn't jump.

### Directions, seen from behind your team

- **Set (right thumb):** up-left or left is the left-side hitter, up is the middle, up-right or right
  is the right side, down is the back-row pipe, down-left and down-right are the back-row A and D.
  If a direction has no live hitter, it picks the nearest live one by angle. If two live hitters
  share a direction (a middle running a slide and an opposite, say), the one whose approach ends
  nearest that side keeps it and the other moves to the nearest free direction **(my call)**.
- **Serve and kill zones:** up-left, up and up-right are deep left, deep middle and deep right. Left
  and right (and down-left and down-right) are the sharp short-court angles. Down is the middle
  seam.
- **Soft hit zones:** no push or up is the AI's tip spot. Left and right are short to that
  side. Up-left and up-right are a roll shot over the block to that side's mid-court. **Any down
  direction is TOOL:** hit off the block's hands. The blockers' hands glow instead of the floor.
- **Dump zones:** left, up and right are short left, middle and right. Up-left and up-right are the
  deep corners. No push or down is the AI's spot.
- **Block:** the set's map seen from the other side, so their outside hitter is on your right. Down
  is their pipe, and the down diagonals are their other back-row hitters. An empty direction picks
  the nearest live hitter, as for sets.
- A right-thumb set with no push never dumps.

Exact zone centers and sizes are the builder's. They must be big, must cover the court, and a lit
zone must show where the ball will be aimed. Timing still decides how far it wanders.

### New rules in SpikeCore

- A strike carries its **shot**: power, tip, roll or tool. Today a tip is only inferred from an aim
  near the net. AI hitters keep choosing as they do now.
- **Tool:** against a block that is up and lined up, timing decides between off-the-hands for the
  point, a soft touch, and a stuff. With no block up it's a weak swing that often sails out. A human
  blocker's timing counts too: a PERFECT jump makes a PERFECT tool about a coin flip, and a missed
  or badly timed jump is no block up **(my call)**.
  On average a PERFECT tool must be no better than a PERFECT kill to an open zone. It's the answer
  to a good block, not the best shot in the game. The builder tunes it with `spikesim`.
- **Dump:** a human dump has an aim and is graded like any touch. Today's limits stay: front row
  only, off a good enough pass, and only by the setter. Otherwise the left thumb sets the AI's
  choice.

### What you see

- **Lit choice:** the zone (or the hitter, lane and label) you're choosing is bright. The others keep
  today's faint glow. Set labels become labels only, never tap targets.
- **Corner hints:** while a window is yours, a faint word sits above each bottom corner (KILL and
  TIP, SET and DUMP, JUMP and FLOAT; TOOL replaces TIP while you point down). They aren't buttons,
  they have no background, and after 5 good uses of a touch its hints stop **(my call)**.
- Timing ring and grades stay as they are. The ring doesn't follow the thumb.
- The top prompt stays one word: AIM!, SET!, PASS!, BLOCK!, SERVE!

### Gamepad

| Pad | Does |
|---|---|
| Right trigger or A | The right thumb: press, hold, release |
| Left trigger or X | The left thumb |
| Left stick or d-pad | The push, with the same 8 directions |

The stick's last direction before the button is released is the aim, with the same 50 ms rule. The
huddle controls stay as they are. Both the touch screen and the pad feed one device-independent
layer (button down, direction, button up) that makes SpikeCore actions. The layer has no screen
coordinates, so a future console only writes a new front end for it.

## 2. The camera

- **In a match a person plays, the camera is behind their team** for the serve, receive, pass, set,
  hit, block and dig, whoever has the ball. It's high enough to see all six of your players, the
  net, and the whole other court, which is what you aim at.
- It may ease a little with the play (toward the ball's side, closer on a hit), but it never turns
  enough to change what a direction means **(my call)**.
- On two phones, each sees behind its own team.
- The side view stays for `-demo autoplay`, where nobody plays. The huddle and argument shots stay.
- Cinematic shots (below) may go anywhere, and return to the same behind-the-team shot.

## 3. Slow time

Two kinds, both run by the shared match, so phones always agree:

### Decision time

- It applies to each touch a human owns: pass, dig, set, hit, and the block (during their set).
  Serves are excluded, because you choose when to toss **(my call)**.
- **Extra time by level: Easy +1.0 s, Medium +0.5 s, Hard none (my call for the numbers).** In Play
  Together it's the host's level. A human's touch slows the match for everyone.
- The match eases into slow motion when the touch's window opens, and back out, with **the last
  0.3 s before the contact (or the block's jump) at full speed.** For a flight too short for that,
  the full-speed part is the last half of what's left.
  A quick's block keeps a short ease (8 ticks, or half the flight if that's shorter), so its jump can
  come before full speed is back; a jump timed WAY EARLY or WAY LATE never blocks.
- **Grades and the closing ring run on real time,** so PERFECT is ±60 ms of your own time even when
  a quick has the match nearly frozen, and the ring closes steadily. Slow time never widens the
  timing **(my call)**.
- **Digs:** the window opens, as now, once the ball is past the block, so decision time starts
  there. A ball that comes off the block is a new flight and gets its own.
- A whole second is the most it adds to one flight, whatever the flight's length. A quick set
  nearly freezes.
- Bots get no extra advantage: everyone and everything slows together.

### Big plays

| Play | When | Slow motion, in real seconds |
|---|---|---|
| Kill, ace | The ball is about to land | about 1.8 |
| Stuff block | The ball is about to land | about 1.8 |
| Great dig | A hard-driven ball dug nearly perfectly, either team | about 0.9 |
| Butter set | A human's PERFECT set that they aimed | about 0.7 |
| Block touch | A human's GOOD or PERFECT jump that slows the ball, not a stuff | about 0.7 |

- Each nearly stops time (about 10% speed), with its own camera move, a banner (DIG!, BUTTER!,
  TOUCH!, and the ones we have), a haptic thump, a crowd swell and a low whoosh, all original or
  synthesized. Kills, aces and stuffs also keep the shake and the teammates' reactions.
- **Then back to you:** after a mid-rally big play, the camera returns behind your team while time
  is still slow, taking about half a second, and only then does decision time for the next touch
  start. You're never asked to aim while the camera is moving. The last 0.3 s is still full speed.
- **Limits (my call):** at most one mid-rally big play per side per possession, and three per rally.
  Point-ending ones always play.
- **Two phones:** slow motion starts at once on the phone whose player made the play. A touch the
  other phone only guesses at never starts a big play. It starts there when the real touch arrives.
  Banners and points still wait for the host's confirmation, as now. A corrected prediction also
  corrects the slow motion.
- **Setting: Big-play slow-mo: All, Points only, Off.** In Play Together the host's choice applies
  to the match. Decision time is the level's and has no separate setting **(my call)**.
- **Reduce Motion** keeps the slow motion and the banner but not the camera flight.

### The ball slam

JD's son's idea, 2026-11-30: the ball squashes on the floor, time lets go, and it flies off.

- **When:** a power hit that nobody digs, blocks or touches and that lands at 16 m/s or faster, and
  every BOUNCE! **(my call for the speed)**. Tips, rolls, dumps, tools and stuffs don't slam.
- **The squash:** slow motion runs right down to the floor. As the ball touches, it flattens to
  about a third of its height and half as wide again, with a ring of dust, and holds at the slowest
  for a quarter of a second of real time, from the very frame of the smack.
- **The launch:** then slow motion is over. Time is back to full speed in a tenth of a second, and
  the ball stretches and rockets off along its real bounce, up and out of the picture, BOUNCE!
  highest. It happens with all five power effects, and the effect, the word and the celebration carry
  on without the ball.
- **One answer for both phones:** the match decides that a landing is a slam and holds time there,
  so it is the same on both. The squash and the flight off are only drawn: the rules' ball is
  on the floor as ever, and a match with no humans doesn't change. The drawn path has no jump in it,
  and is gone by the next huddle, when the ball is back with the server. A correction, a new serve
  or leaving the match clears it.
- **The camera** tilts after the ball for a moment, then settles. With Reduce Motion the ball still
  squashes and flies, and the camera stays still.
- **Feel:** a rubbery smack, a strong thump and a crowd "ooh" at the squash; a whoosh and a light tap
  as it leaves.

### The words

JD, 2026-11-30: use the real words volleyball players use. They come from published volleyball
glossaries (sources below). A play's situation picks its pool, and the word is random in the pool.

| Play | Words |
|---|---|
| Hard kill | KILL! THUMP! BANG! |
| Hard kill that lands steep, in front of the 3 m line | BOUNCE! BOUNCETOWN! |
| Tip kill | TIP! DINK! |
| Roll shot kill | ROLL SHOT! |
| Kill off the block | TOOL! WIPE! SWIPE! |
| Dump kill | DUMP! |
| Stuff block | ROOF! STUFF! HOUSE! |
| Block touch | TOUCH! |
| Ace | ACE! |
| Ace nobody could reach, between two passers | CAMPFIRE! SEAM! |
| Great dig | DIG! EASY! |
| Great dig at full stretch | PANCAKE! |
| Butter set | BUTTER! NECTAR! SAUCE! SMOOTHIE! |
| Perfect pass (a quick flash by the passer, no slow motion) | DIME! |

Left out because this is a kids' game: six-pack, facial, tattoo, beer and the violent ones.
OVERKILL! and YUMMY! (killing an overpass) and JOUST! wait until the game has those plays.

Sources: [Javelin](https://www.javelinsportsinc.com/posts/84-volleyball-slang-terms-definitions),
[PlayingVolley](https://www.playingvolley.com/volleyball-terms-every-player-must-know/),
[Sports Foundation](https://sportsfoundation.org/volleyball-lingo/),
[Wikipedia](https://en.wikipedia.org/wiki/Volleyball_jargon).

### Random effects

JD: "cool randomized effects for each one." Each big play draws one effect from its pool. The pick
comes from the shared match, so both phones show the same one, and a pool never repeats its last
effect. The pools are **(my call)**, and all of it is original, cartoony and kid-safe:

| Play | Effects |
|---|---|
| Hard kill, bounce | **Crater:** the floor cracks and a shock ring runs out. **Comet:** a fire trail, low orbit camera. **Comic:** freeze frame, speed lines, halftone burst. **Floor cam:** looking up as the ball drops past the lens. **Confetti:** cannons from both posts |
| Tip, roll shot, dump | **Feather:** the ball drifts with falling feathers. **Paper plane:** a dotted loop-the-loop trail. **Sneaky:** the lights dim to one spotlight on the ball. **Bubble:** the ball lands in a pop of bubbles |
| Tool | **Pinball:** bumpers flash and ding off the hands. **Wobble:** the blockers' arms wobble like jelly. **Ricochet:** a zig-zag light trail |
| Stuff | **Brick wall:** bricks stack up at the hands and the ball smacks off. **Giant hands:** the blocker's hands swell. **Gate:** a shutter slams down along the net. **Under-net cam:** looking up at the roof |
| Block touch | **Sparks** off the fingertips. **Glass:** a ripple through the air where it was touched |
| Ace | **Lightning** strikes the spot. **Bullseye:** target rings light up. **Dizzy:** stars circle the passers' heads. CAMPFIRE! always shows a little campfire where it lands |
| Great dig | **Skid:** a dust trail and skid marks. **Echo:** ghost after-images of the dive. **Ripple:** the floor waves like water. **Ball cam.** PANCAKE! always stamps a pancake on the floor under the hand |
| Butter set | **Golden drip:** a melting butter trail. **Halo:** light around the setter's hands. **Gem:** the ball glints and spins close up. **Ribbon:** a sparkle ribbon to the hitter |

An effect never covers a player's next aim: everything is gone before control comes back. The ball
stays visible throughout. With Reduce Motion, only effects that don't move the camera are drawn.

### How it fits (builder's choice of details)

- The match runs at the same 60 steps a second. In slow time the shared state decides, from
  itself alone, how fast **play time** advances against real steps. The rules (flights, movement,
  timing, AI) read play time only and don't change. Input stamps and the network stay on real
  steps. A straightforward way is to count play steps separately from real steps and take a play
  step only when enough real steps have gone by, drawing between them.
- It must be deterministic, must replay and rewind with the rest of the state, and must give a match
  with no humans exactly the same plays and scores it gives today.
- Touch windows carry the real step of the contact, so grading, the ring and the rewind cap all use
  real time.
- Big plays are a match setting: off in `spikesim` and tests by default, points only in
  `-demo autoplay`.
- The drawn-in-the-past slow motion in `Presentation` goes away: the picture is always the live
  match, smoothly interpolated at the slow rate.
- The network version goes up with each build that changes the inputs or the shared state, so
  phones on different builds are told they can't play together.

## Testing

- SpikeCore: each shot's outcomes and tuning bands; level-by-level extra time (the flight takes
  its usual length plus the extra, within a step); the 0.3 s tail at full speed; grades
  in real time on the fastest quick at Easy; the limits on big plays; determinism and replays with slow time; no-human matches unchanged.
- SpikeNet: two humans with latency and loss stay in step through slow time, and late touches are
  still judged fairly.
- The app: the stick (dead zone, hysteresis, lift lock, early hold, early release, both thumbs),
  every direction map from behind either team, camera framing on SE and 17 Pro, and the gamepad
  giving the same actions as thumbs.
- `-demo assist` plays with the new controls, so it can be watched on the simulator.
- Screenshots and a short recording of each big play in `docs/art/`.

## Order

Three builds, each shipped to TestFlight so JD can feel it **(my call)**:

1. The camera behind your team and thumb controls.
2. Decision time.
3. Big plays.

## Left to the builder

Zone sizes, exact camera framing, easing curves, effects, tuning numbers, and file structure.
