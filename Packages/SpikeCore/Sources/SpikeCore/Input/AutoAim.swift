/// The choice made when the left thumb isn't pushing: decent, not the best.
/// Fixed per contact from the match seed and contact number alone (never
/// `GameState.rng`) so what is lit stays put while you hold.
public enum AutoAim {
    /// Where a serve, attack or dump (`.set`, `.tip`) goes for `shot`.
    public static func aim(_ c: ContactID, _ kind: TouchKind, shot: Shot, _ s: GameState) -> PadAim? {
        guard let p = s.pending, p.id == c, p.kind == kind else { return nil }
        let side = p.team
        switch kind {
        case .serve:
            var rng = rng(c, s, salt: 1)
            let zones = AimPad.zones(kind, shot: shot, side: side, s).map(\.1)
            return zones.isEmpty ? nil : zones[rng.int(in: 0..<zones.count)]
        case .attack:
            switch shot {
            case .power, .downBall, .powerTip, .tip:
                var rng = rng(c, s, salt: 1)
                let zones = AimPad.zones(kind, shot: shot, side: side, s).map(\.1)
                guard !zones.isEmpty else { return nil }
                let a = zones[rng.int(in: 0..<zones.count)], b = zones[rng.int(in: 0..<zones.count)]
                // The better of two against where their defense plays this lane.
                let defense = BaseSpots.perimeter(against: s.notes.play.map { PlayBook.spec($0).lane } ?? .middle)
                func gap(_ aim: PadAim) -> Float {
                    let spot = LocalFrame.toLocal(aim.spot, team: side.other)
                    return PerimeterRole.allCases.map { defense[$0].distance(to: spot) }.min()!
                }
                return gap(b) > gap(a) ? b : a
            case .roll:
                var spot = tip(c, side: side, s)
                spot.shot = shot
                return spot
            case .tool:
                return AimPad.aim(.attack, shot: .tool, .down, side: side, s)
            default:
                return nil
            }
        case .set where shot == .tip:
            return tip(c, side: side, s)
        default:
            return nil
        }
    }

    /// The hitter pending set `c` goes to, never a dump; nil if `c` isn't one.
    public static func hitter(_ c: ContactID, _ s: GameState) -> AthleteID? {
        guard let p = s.pending, p.id == c, p.kind == .set else { return nil }
        return hitter(p, s)
    }

    /// The live hitter whose attack and call the game likes best, give or
    /// take a roll of the dice of their own.
    static func hitter(_ c: PendingContact, _ s: GameState) -> AthleteID? {
        guard let setter = c.athlete else { return nil }
        let roster = s.rosters[c.team.rawValue]
        var rng = rng(c.id, s, salt: 2)
        let luck = Dictionary(uniqueKeysWithValues: roster.athletes.map { ($0.id, rng.unit()) })
        let options = SetterAI.options(s, team: c.team, passQuality: s.notes.passQuality, setter: setter)
            .filter { $0.call != .dump }
        func score(_ o: SetterAI.Option) -> Float {
            Tuning.setterAttackWeight * roster[o.hitter].traits.attack + SetterAI.habit(s.settings.gameType, o.call)
                + luck[o.hitter]!
        }
        return options.max { score($0) < score($1) }?.hitter
    }

    /// The AI's short spot for a tip or a dump: behind the block, within
    /// reach of where the ball is met.
    static func tip(_ c: ContactID, side: TeamSide, _ s: GameState) -> PadAim {
        var rng = rng(c, s, salt: 3)
        let l = AimPad.ballAcross(side, s) + rng.float(in: -2.5...2.5)
        return PadAim(spot: AimPad.over(rng.float(in: 0.8...1.8), min(max(l, -3.9), 3.9), side), shot: .tip)
    }

    /// A generator of its own for each contact and use.
    private static func rng(_ c: ContactID, _ s: GameState, salt: UInt64) -> SeededRNG {
        var mix = SeededRNG(seed: s.settings.seed ^ (UInt64(c.raw) << 8 | salt) &* 0xD6E8_FEB8_6659_FD93)
        return SeededRNG(seed: mix.next())
    }
}
