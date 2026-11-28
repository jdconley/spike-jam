# Radial huddle: tap a player, pick from a ring

A short design. It changes §4.1 (control model) and §4.3 (huddle) of
`2026-11-26-spike-jam-design.md`.

## Why

JD and his son played the first TestFlight build. The huddle was confusing: a grid of chips
and call buttons, with a strip of player buttons across the bottom, and no way to tell what to
tap or what the buttons meant. JD wants it to feel like a video game, not a form: "see all the
players on the court, and set what play they're going to do by tapping on them... like a tower
defense game, when you upgrade a tower, you tap on one, then the options appear around them in
a circular menu... one tap to choose which play they're running, and also a tap to play as that
player."

## Goals

- **A kid knows what to do in the huddle without being told.** There's one rule: tap a player.
- **Both choices take one tap each:** which play a player runs, and who you play as.
- **The court is the menu.** There are no lists, no rows of buttons and no bottom strip.
- **No persistent buttons, in the huddle or during a rally** (JD, 2026-11-28: "i dont want
  those persistent buttons on the bottom of the screen"). Controls appear only where you
  tapped and go away after.
- **The timing ring is translucent** (JD, 2026-11-28: "the ring should be translucent it stands
  out too much. the motion is enough to understand what is happening.").
- **The huddle lasts at least 10 s.** It ends early once every human taps READY. (The serve
  and camera work ships the 10 s separately.)

## Non-goals

- Switching players mid-rally (JD, 2026-11-28: "huddle only"). Your pick holds until the next
  huddle. "Follow the ball" still moves you to whoever plays the ball, because that is what
  the pick means.
- Full play diagrams with tempo arcs for every hitter at once. That stays plan 7.
- Changing the play catalog or the AI.

## Anti-goals

- Text a kid has to read before they can play.
- A tap during a rally that does something other than a volleyball touch.

## Approaches considered

1. **Radial menu on the 3D court (chosen).** The huddle camera looks down over your half, with
   your six players standing in the formation they're about to play. Tapping a player opens a
   ring of round buttons around them, drawn as a SwiftUI overlay at the player's projected
   screen position. This is what JD described, and it matches in-world radial menus in games:
   Kingdom Rush's tower ring, and Tolan's ring of buttons around a selected object (Mobbin).
2. **A 2D top-down court card with the ring on dot tokens.** It's simpler to lay out, but it
   looks like the current panel, and JD asked for a game HUD.
3. **Keep the panel and add icons and labels.** It's cheap, but it doesn't fix "I don't know
   what to tap."

## The design

- **Huddle view:**
  - The camera eases to a high three-quarter view over your own half.
  - Your six on-court players stand at the spots the rotation puts them in (serve or receive).
  - Each player has a floating tag with their jersey number and their current play
    (e.g. "#7 · 4"). Non-attackers, such as the libero, show only the number.
  - The player you're playing as wears a glowing ring on the floor and a "ME" badge.
  - A teammate's pick (two humans on one team) shows their nickname badge, and you can't
    take that player.
- **Tap a player.** A ring of 3–6 big round buttons fans out around them:
  - **ME:** play as this player. You can't pick an athlete a teammate already took.
  - **That player's live plays,** drawn from `PlayBook`/`liveCalls` for their role and row.
    For example, an outside gets 4, GO, HUT and 32; a middle gets 1, 31, SLIDE and 5; a
    front-row setter gets DUMP; a back-row OH gets PIPE.
  - Each play button has its name in big letters and a tiny route glyph. Pressing one, or
    hovering on it, draws that play's approach arrow and set spot on the court, so you see
    what it means without reading. A long press shows the one-line `meaning`.
  - The current play has a check mark.
  - One tap picks; the ring closes with a pop. A tap on empty court, or on another player,
    closes it or moves it.
- **Follow the ball:** a BALL slice in every player's ring. Picking it means you play whoever
  touches the ball next. It's the default pick, as now. While you follow the ball, no player
  wears the ME ring; a small ball icon sits by the score instead. There is no standalone ball
  button.
- **Top bar:** the huddle countdown (≥10 s) as a thin draining bar along the top edge, and a
  READY pill in the top bar beside the score. Both exist only during the huddle and leave with
  it. Nothing sits along the bottom of the screen, ever.
- **During a rally** the screen holds only the score, the quit X and the prompt line.
- **Timing ring, for every touch (serve, pass, set, hit, block):** draw it translucent: a thin
  stroke at about 35% opacity, with the inner target disc at about 20%. Keep the closing motion
  and the grade colors (it may brighten a little in the PERFECT window), but it must never be
  the boldest thing on screen. The aim reticle gets the same treatment.
- **Tags:** only your own six players get tags, and only during the huddle. During a rally,
  drop them, or show at most the number of the player you're playing as. Opponents never get
  tags; they overlapped into clutter in the playtest 5 screenshots.
- **What's removed:**
  - `SwitchStrip` and its chips, in the huddle and during rallies.
  - Mid-rally `switchTo` from touch and from the controller's shoulder buttons.
  - The old `HuddleView` panel.
  - The black pill at the left edge of the screen (visible in `docs/art/serve-ring.png`).
    Find what draws it and remove it.
- **Controller:**
  - The left stick moves a highlight between players; A opens the ring.
  - The stick picks a slice and A confirms; B closes the ring.
  - Y toggles follow-the-ball; Start is READY.
- **Networking:** the actions are unchanged (`pick`, `call`, `ready`). Nothing new goes over
  the wire.

## Left to the builder

- The ring's geometry, so it stays on screen near the edges (flip or arc it), and its
  animation.
- The huddle camera's exact framing on SE and 17 Pro.
- The route glyph art.
- Whether SpikeCore keeps `switchTo` for later modes. The UI just stops sending it.
