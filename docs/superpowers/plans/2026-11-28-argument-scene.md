# Arguing with the referee

JD: "can you make the players argue about a call randomly a couple times during the match. make it
cartoony and fun looking. use speech bubbles. make it take like 20 seconds. back and forth with head
ref. make it funny. use fake cursing maybe. refs sometimes yellow card the player."

## When (SpikeCore, `Rules/Disputes.swift`)

The decision is SpikeCore's, so the host stays authoritative and every phone shows the same scene.
It doesn't touch `GameState.rng`, so a match plays the same points with or without it (tested).
Every choice is a hash of the match seed, the rally's number and a salt.

- **The trigger is a close call** at the end of a rally, read from where the ball came down:
  - a ball within 0.6 m of a line, in or out;
  - a kill or ace landing out, which came off a player ("I never touched it!");
  - a ball into the net.
- **The odds** are 30% for each eligible close call, which comes to about two a match. A test
  over 60 bot matches keeps the mean between 1.5 and 2.5.
- **The limits:**
  - never before rally 5;
  - at least 4 rallies after the last dispute;
  - at most 3 a match;
  - never at match point, before or after the rally (the match is one set, so set point is
    match point).
- **The cast:** the team that lost the point argues. The arguer is whoever touched the ball last
  if it was one of theirs, otherwise a random on-court player who isn't the libero. A teammate joins
  half the time.
- **The ending:**
  - a yellow card, 1/3 of the time;
  - the player storms off, about 1/9;
  - otherwise the referee holds firm.
- **The phase:**
  - It goes point, then the dead ball (the officials' signals), then `Phase.dispute(untilTick:)`
    for `Tuning.disputeSeconds` (20 s), then the huddle with humans or the serve without.
  - It ends early when every human has sent `ready`. That's the huddle's action, reused, so a tap
    anywhere skips it.
  - The arguers storm over to the first referee's stand and walk back in the last 3 s.
- **A yellow card** is a warning with no penalty, as in the rules. It is recorded in
  `disputes.cards` for the rest of the set.
- **The wire:** `DynamicState` carries `disputes`, the string table gains the new names, and
  `Wire.version` goes to 2.

## The scene (App)

- **`Argument`** (pure, tested) holds six scripts, each a different exchange.
  - A call-specific opener comes first, then the script, then an ending.
  - Each line has variants. The match's disputes take different scripts, in an order the seed
    shuffles.
  - Eight bubbles of about 2.25 s each follow a 1.6 s walk over, for about 20 s in all.
  - The second referee or a line judge chimes in once in some scripts.
  - The lines are kid-safe. The cursing is grawlix ("#@$%&!") under a censor bleep. A test holds
    every line against a list of words that must never appear.
- **`ArgumentPlayer`** plays it from the drawn state and clock:
  - the arguers' cartoon poses: arm waving, stomping, pointing at the line, hands on the head,
    kicking the floor;
  - the referee's poses: wagging a finger, pointing at the eyes, and the yellow card held high
    toward the player (the FIVB sanction signal);
  - the sounds: a gibberish babble per bubble (synthesized pitched syllables), the bleep, and for
    the card the whistle and a crowd "ooooh".
- **`ArgumentHUD`** shows the speech bubble over the speaker's head, projected like the tags. It
  pops in and wobbles. A "TAP TO SKIP" hint shows after the first bubble until you tap.
- **The camera** cuts to a two-shot of the player and the stand, and back for the serve.
- **The scoreboard** shows a small yellow card with the player's number for the rest of the set.
- **The volume** of the babble comes under the "Ref argument voices" switch in Settings.

## Order and wait

With humans, the wait goes dead ball (1.5 s), then the dispute (up to 20 s, skippable), then the
huddle (10 s, READY ends it). A dispute comes about twice a match, and one tap skips it.

## Checks

- **SpikeCore `DisputeTests`:**
  - close calls;
  - eligibility: first rally, gap, cap and match point;
  - about twice a match;
  - determinism from the seed, and the rallies unchanged;
  - skipped when every human taps, and not when only one of two does;
  - cards standing for the set;
  - the arguers reaching the stand.
- **App `ArgumentTests`:** timing, no repeated scripts, endings, kid-safe lines, playing from
  the state, babble and "ooh" spectra, and the scoreboard cards.
- **Screenshots:** `docs/art/argument.png` and `docs/art/yellow-card.png`.
