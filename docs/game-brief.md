# Game brief

One page: what Spike Jam is for, and what to protect. The rules and the reasons behind them are in the
[design spec](superpowers/specs/2026-11-26-spike-jam-design.md).

- **Promise:** You are the player everyone in the gym is watching. You time the touch that wins the point, and it feels loud, fast and a little ridiculous.
- **Player:** Teens and young adults who play volleyball, and parents who grew up on 90s arcade sports games. On a phone, alone for five minutes, or with a friend on the same Wi-Fi.
- **Feelings, in order:** sensation (every hit lands), challenge (my timing did that), fellowship (your team, your rival, your friend across the net).
- **Core skill:** timing. You get better at tapping as the rings meet, and you can tell because GOOD turns into PERFECT and the combo gets longer. Classic adds aim and shot choice.
- **Loop:** read the ball → tap on green → hear and see how it went → do it again, about every second and a half. A rally is a handful of those. A match to five takes a few minutes.
- **Signature:** eight clean touches in a row, your team catches fire, and the next swing slams into slow motion with a word the size of the screen.
- **Ends when:** someone gets to five. You want another go because your best combo is on the card, or the next chapter is one win away.
- **Not doing:** currencies, energy, daily streaks, ads, or anything that makes you wait or pay to play.

## Rules of thumb

- **Arcade is one tap a touch.** Never add a second button. Depth comes from timing and from what a run of it earns.
- **Clean timing beats fast tapping.** One early tap is forgiven, and a string of them isn't.
- **A combo has to pay.** It lights your team up at `Tuning.comboFire`, and only a bad touch puts it out.
- **One loud thing at a time.** A big play's word has the screen to itself. The bench and the banners wait.
- **Yours and theirs look different.** If the other side catches fire, it says whose fire it is.

## Arcade in numbers

From `spikesim`, first to five, men's rules, 200 matches a row, combo fire at 8. Skill is a simulated thumb's timing, from 0 to 1.

| Player | Clean touches | Catches fire | First fire after | Wins, easy | Wins, medium |
|---|---|---|---|---|---|
| Beginner (0.2) | 85% | 70% of matches | 3.7 rallies | 62% | 32% |
| Middling (0.5) | 93% | 91% | 2.9 rallies | 80% | 62% |
| Good (0.7) | 97% | nearly all | 2.4 rallies | 91% | 74% |
| Expert (0.9) | 100% | all | 2.1 rallies | 94% | 89% |
| Taps nonstop | 32% | never | – | 77% | 41% |

To run a row again:

```
swift run -c release --package-path Packages/SpikeCore spikesim --matches 200 --points 5 --winby 1 \
  --humans home --style oneTap --skill 0.5 --difficulty easy --tempo fast --bigplays all --combofire 8
```

These are robots. They say whether the numbers hang together, not whether it's fun: that takes people.
