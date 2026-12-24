import CoreGraphics
import Foundation
import SpikeCore

/// The huddle on the court (radial huddle design): tap one of your players and a ring of round
/// buttons opens around them, ME, their plays and BALL; one tap picks and the ring closes. The
/// controller drives the same ring. Everything here sends only `pick`, `call` and `ready`.
extension HUDModel {
    /// Within this many points of a player's body (feet to head), a tap is on them.
    static let tapReach: CGFloat = 44
    /// How long a picked play stays drawn on the court after its ring closes.
    static let showPlayFor = 1.5

    /// The plays `id` can run from where they stand: their role and row (`PlayBook.calls`).
    static func callOptions(_ id: AthleteID, _ s: GameState) -> [PlayCall] {
        let lineup = s.lineups[id.team.rawValue]
        guard let zone = lineup.zone(of: id, isServing: s.isServing(id.team)) else { return [] }
        return PlayBook.calls(for: s.rosters[id.team.rawValue][id].position, frontRow: zone.isFrontRow, system: lineup.system)
    }

    /// The ring around `id`: ME, their plays, BALL. `pick` is `human`'s pick (with taps the state
    /// doesn't show yet), `call` the play `id` runs now. ME is locked when a teammate plays them.
    static func slices(for id: AthleteID, _ s: GameState, human: HumanID, pick: Pick, call: PlayCall?) -> [Slice] {
        let locked = takenBy(id, s, human: human) != nil
        var out = [Slice(kind: .me, label: "ME", checked: playedAs(pick, human: human, s) == id, locked: locked)]
        for c in callOptions(id, s) {
            out.append(Slice(kind: .play(c), label: c.display, checked: c == call, locked: false))
        }
        out.append(Slice(kind: .ball, label: "BALL", checked: pick == .ball, locked: false))
        return out
    }

    /// Who on court `human` plays with `pick` (the pick follows the person: a picked middle the
    /// libero replaced is played as the libero). Nil when following the ball.
    static func playedAs(_ pick: Pick, human: HumanID, _ s: GameState) -> AthleteID? {
        guard case .athlete = pick, let i = s.humans.firstIndex(where: { $0.id == human }) else { return nil }
        if s.humans[i].current == pick { return controlled(by: human, s) }
        var t = s
        t.humans[i].pick = pick
        t.humans[i].switched = nil
        return controlled(by: human, t)
    }

    /// The teammate (another human on `human`'s team) who plays `id`, if any.
    static func takenBy(_ id: AthleteID, _ s: GameState, human: HumanID) -> HumanID? {
        guard let me = s.human(human) else { return nil }
        for other in s.humans where other.id != human && other.team == me.team {
            for p in [other.pick, other.current] {
                guard case .athlete(let a) = p else { continue }
                if a == id || playedAs(p, human: other.id, s) == id { return other.id }
            }
        }
        return nil
    }

    // MARK: Taps

    /// A tap on the court during the huddle: opens the ring on the player under it, moves it to
    /// another player, or closes it (the same player again, or empty court).
    func tapCourt(at p: CGPoint) {
        guard huddle != nil else { return }
        let hit = nearestPlayer(to: p)
        openAthlete = hit == openAthlete ? nil : hit
        pressed = nil
        meaningFor = nil
        refresh()
    }

    /// One tap on a slice: the pick or the play, and the ring closes.
    func choose(_ k: SliceKind) {
        guard let s = live, let human, let id = openAthlete else { return }
        switch k {
        case .me:
            guard Self.takenBy(id, s, human: human) == nil else { return }
            pick(.athlete(id))
        case .ball:
            pick(.ball)
        case .play(let c):
            guard Self.callOptions(id, s).contains(c) else { return }
            pendingCalls[id] = c
            send?(.call(id, c))
            shown = (c, id, now + Self.showPlayFor)
        }
        openAthlete = nil
        pressed = nil
        meaningFor = nil
        refresh()
    }

    /// A finger down on a slice (or off it, nil): a play shows its approach and set on the court.
    func preview(_ k: SliceKind?) {
        guard pressed != k else { return }
        pressed = k
        refresh()
    }

    /// A long press on a slice: what it means, in one line.
    func explain(_ k: SliceKind) {
        let text: String
        switch k {
        case .me:
            let n = openAthlete.flatMap { id in huddle?.players.first { $0.id == id }?.number }
            text = n.map { "ME: you play as #\($0)" } ?? "ME: you play as them"
        case .ball: text = "BALL: you play whoever touches the ball next"
        case .play(let c): text = c.meaning
        }
        meaningFor = (text, now + 3)
        pressed = k
        refresh()
    }

    /// READY: done in the huddle.
    func tapReady() {
        guard huddle != nil else { return }
        readyTapped = true
        openAthlete = nil
        pressed = nil
        send?(.ready)
        refresh()
    }

    // MARK: The controller (huddle only)

    /// The left stick, screen-down positive: a flick moves the highlight to the next player that
    /// way, or with the ring open picks the slice that way. False outside the huddle.
    @discardableResult
    func controllerStick(_ v: CGPoint) -> Bool {
        guard let h = huddle else {
            stickArmed = true
            return false
        }
        let mag = hypot(v.x, v.y)
        if mag < 0.4 {
            stickArmed = true
            return true
        }
        guard mag > 0.6, stickArmed else { return true }
        stickArmed = false
        let dir = CGPoint(x: v.x / mag, y: v.y / mag)
        if let ring = h.ring {
            func along(_ o: CGPoint) -> CGFloat {
                let m = hypot(o.x, o.y)
                return m < 1 ? -2 : (o.x * dir.x + o.y * dir.y) / m
            }
            pressed = ring.slices.max { along($0.offset) < along($1.offset) }?.kind
        } else {
            let from = highlight ?? defaultHighlight(h)
            highlight = Self.step(from: from, toward: dir, among: h.players) ?? from
        }
        refresh()
        return true
    }

    /// A: opens the ring on the highlighted player, or takes the slice the stick is on.
    @discardableResult
    func controllerA() -> Bool {
        guard let h = huddle else { return false }
        if h.ring != nil {
            if let k = pressed { choose(k) }
        } else if let id = highlight ?? defaultHighlight(h) {
            highlight = id
            openAthlete = id
            pressed = nil
            refresh()
        }
        return true
    }

    /// B: closes the ring.
    @discardableResult
    func controllerB() -> Bool {
        guard huddle != nil else { return false }
        openAthlete = nil
        pressed = nil
        refresh()
        return true
    }

    /// Y: follow the ball, or back to playing the highlighted player.
    @discardableResult
    func controllerY() -> Bool {
        guard let h = huddle else { return false }
        if h.ballPicked {
            let free = h.players.filter { $0.takenBy == nil }
            guard let id = (highlight.flatMap { id in free.first { $0.id == id } } ?? free.first)?.id else { return true }
            pick(.athlete(id))
        } else {
            pick(.ball)
        }
        openAthlete = nil
        pressed = nil
        refresh()
        return true
    }

    /// Start: READY.
    @discardableResult
    func controllerStart() -> Bool {
        guard huddle != nil else { return false }
        tapReady()
        return true
    }

    // MARK: Pieces

    private func pick(_ p: Pick) {
        pendingPick = p
        send?(.pick(p))
    }

    private func refresh() {
        if let s = live { updateHuddle(s) }
    }

    private func defaultHighlight(_ h: HuddleModel) -> AthleteID? {
        h.players.first { $0.me }?.id ?? h.players.first?.id
    }

    /// The nearest player from `from` whose body lies toward `dir` on screen.
    static func step(from: AthleteID?, toward dir: CGPoint, among players: [HuddleModel.Player]) -> AthleteID? {
        guard let from, let origin = players.first(where: { $0.id == from })?.body else { return players.first?.id }
        var best: (AthleteID, CGFloat)?
        for p in players where p.id != from {
            let w = CGPoint(x: p.body.x - origin.x, y: p.body.y - origin.y)
            let ahead = w.x * dir.x + w.y * dir.y
            guard ahead > 1 else { continue }
            let aside = abs(w.x * dir.y - w.y * dir.x)
            let cost = ahead + 2 * aside
            if cost < best?.1 ?? .infinity { best = (p.id, cost) }
        }
        return best?.0
    }

    /// Your player under screen point `p`: the nearest whose body, feet to head, is within reach.
    private func nearestPlayer(to p: CGPoint) -> AthleteID? {
        var best: (AthleteID, CGFloat)?
        for (id, spot) in spots {
            let d = Self.distance(p, spot.floor, spot.head)
            if d <= Self.tapReach, d < best?.1 ?? .infinity { best = (id, d) }
        }
        return best?.0
    }

    /// A tag's rough size on screen: its text, its padding, and the badge over it.
    static func tagSize(_ p: HuddleModel.Player, scale: CGFloat = 1) -> CGSize {
        CGSize(width: (CGFloat(p.tag.count) * 8.5 + 14) * scale, height: (p.me || p.takenBy != nil ? 44 : 22) * scale)
    }

    /// Nudges tags up until none overlaps another: the nearer players (lower on screen) keep
    /// theirs, the ones behind move up.
    static func spreadTags(_ players: inout [HuddleModel.Player], scale: CGFloat = 1) {
        func rect(_ p: HuddleModel.Player) -> CGRect {
            let s = tagSize(p, scale: scale)
            return CGRect(x: p.tagAt.x - s.width / 2, y: p.tagAt.y - s.height + 11 * scale, width: s.width, height: s.height)
        }
        var placed: [CGRect] = []
        for i in players.indices.sorted(by: { players[$0].head.y > players[$1].head.y }) {
            var r = rect(players[i])
            for _ in 0..<8 {
                guard let hit = placed.first(where: { $0.intersects(r.insetBy(dx: 1, dy: 1)) }) else { break }
                let dy = r.maxY - hit.minY + 2
                players[i].tagAt.y -= dy
                r = rect(players[i])
            }
            placed.append(r)
        }
    }

    /// From `p` to the segment `a`–`b`.
    static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let ab = CGPoint(x: b.x - a.x, y: b.y - a.y)
        let len2 = ab.x * ab.x + ab.y * ab.y
        let t = len2 < 1e-6 ? 0 : min(max(((p.x - a.x) * ab.x + (p.y - a.y) * ab.y) / len2, 0), 1)
        return hypot(p.x - (a.x + ab.x * t), p.y - (a.y + ab.y * t))
    }

    /// Where the ring may go: the safe area below the top bar.
    var ringBounds: CGRect {
        let l = layout.size.width > 0 ? layout : HUDLayout(size: viewSize)
        let top = l.topBand + 4
        let bottom = l.size.height - max(l.insets.bottom, HUDLayout.edge)
        return CGRect(x: l.leading, y: top, width: max(l.size.width - l.leading - l.trailing, 0), height: max(bottom - top, 0))
    }

    /// Play `c` on screen for `side`: where its approach starts, the set's spot on the floor and
    /// in the air.
    private func playPreview(_ c: PlayCall, _ side: TeamSide, _ s: GameState) -> PlayPreview? {
        guard let view = projector else { return nil }
        let start = LocalFrame.toWorld(PlayBook.approachStart(c), team: side)
        let set = PlayBook.setPoint(c, team: side, net: s.settings.gameType.netHeight)
        guard let from = view.point(start, height: 0), let to = view.point(Vec2(x: set.x, z: set.z), height: 0),
              let air = view.point(set) else { return nil }
        return PlayPreview(call: c, from: from, to: to, set: air)
    }

    /// The play `id` runs now (with taps the state doesn't show yet); nil with no plays.
    private func currentCall(_ id: AthleteID, _ s: GameState) -> PlayCall? {
        guard !Self.callOptions(id, s).isEmpty else { return nil }
        let side = id.team.rawValue
        return pendingCalls[id] ?? s.calls[side].call(for: id, lineup: s.lineups[side], roster: s.rosters[side],
                                                      game: s.settings.gameType, isServing: s.isServing(id.team))
    }

    /// The huddle as drawn, from the state, this frame's spots and the taps made.
    func updateHuddle(_ s: GameState) {
        guard let human, let slot = s.human(human), case .huddle(let until) = s.phase else {
            pendingCalls = [:]
            pendingPick = nil
            readyTapped = false
            meaningFor = nil
            openAthlete = nil
            pressed = nil
            shown = nil
            highlight = nil
            stickArmed = true
            set(\.huddle, nil)
            return
        }
        let side = slot.team
        let lineup = s.lineups[side.rawValue], roster = s.rosters[side.rawValue]
        let serving = s.isServing(side)
        // Taps the state already shows are no longer pending.
        for (id, call) in pendingCalls where s.calls[side.rawValue].byAthlete[id] == call { pendingCalls[id] = nil }
        if pendingPick == slot.pick { pendingPick = nil }
        let pick = pendingPick ?? slot.pick
        let me = Self.playedAs(pick, human: human, s)
        var players: [HuddleModel.Player] = []
        for z in [Zone.z4, .z3, .z2, .z5, .z6, .z1] {
            let id = lineup.occupant(z, isServing: serving)
            guard let spot = spots[id] else { continue }
            let number = roster[id].number
            let call = currentCall(id, s)
            let taker = Self.takenBy(id, s, human: human)
            players.append(HuddleModel.Player(id: id, number: number, tag: call.map { "#\(number) · \($0.display)" } ?? "#\(number)",
                                              head: spot.head, body: spot.body, floor: spot.floor, tagAt: spot.head,
                                              call: call, me: me == id,
                                              takenBy: taker.map { nickname($0) ?? "TEAMMATE" }))
        }
        Self.spreadTags(&players, scale: layout.scale)
        var ring: RadialRing?
        if let id = openAthlete, let spot = spots[id] {
            var slices = Self.slices(for: id, s, human: human, pick: pick, call: currentCall(id, s))
            var bounds = ringBounds
            let l = layout.size.width > 0 ? layout : HUDLayout(size: viewSize)
            let ready = l.readyRect
            let reach: CGFloat = 80 + RadialLayout.button / 2 + 6
            if spot.body.x + reach > ready.minX, spot.body.y + reach > ready.minY {
                bounds.size.height = max(ready.minY - 6 - bounds.minY, RadialLayout.button + 4)
            }
            let offsets = RadialLayout.offsets(count: slices.count, center: spot.body, bounds: bounds)
            for i in slices.indices {
                slices[i].offset = offsets[i]
                slices[i].selected = slices[i].kind == pressed
            }
            ring = RadialRing(athlete: id, center: spot.body, slices: slices)
        }
        var preview: PlayPreview?
        if ring != nil, case .play(let c)? = pressed {
            preview = playPreview(c, side, s)
        } else if let sh = shown, sh.until > now {
            preview = playPreview(sh.call, side, s)
        } else {
            shown = nil
        }
        if let m = meaningFor, m.until < now { meaningFor = nil }
        set(\.followsBall, pick == .ball)
        let total = Tuning.huddleSeconds * Double(Tuning.stepsPerSecond)
        let fraction = min(max(Double(until - s.tick) / total, 0), 1)
        set(\.huddle, HuddleModel(players: players, ring: ring, preview: preview, highlight: highlight, ballPicked: pick == .ball,
                                  fraction: fraction, ready: readyTapped || slot.ready, serving: serving,
                                  meaning: meaningFor?.text))
    }
}
