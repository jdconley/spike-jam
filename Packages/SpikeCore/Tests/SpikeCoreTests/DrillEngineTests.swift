import Testing
@testable import SpikeCore

@Suite("Skills Camp DrillEngine")
struct DrillEngineTests {
    /// Drives a drill session with an automated player closure whenever a human window is open.
    private func runDrill(_ session: inout DrillSession, maxSteps: Int = 5000,
                          stopWhenComplete: Bool = true,
                          act: (_ session: DrillSession, _ window: (id: ContactID, kind: TouchKind, contactStep: Int)) -> [PlayerInput]) {
        var activeWindow: (id: ContactID, kind: TouchKind, contactStep: Int)?
        var actedContacts: Set<ContactID> = []
        var tossSentFor: Set<ContactID> = []
        var serveTossedReady: Set<ContactID> = []

        for _ in 0..<maxSteps {
            var inputs: [PlayerInput] = []
            if let w = activeWindow {
                if w.kind == .serve && !tossSentFor.contains(w.id) {
                    inputs.append(PlayerInput(human: session.human, tick: session.state.step, action: .press(contact: w.id)))
                    tossSentFor.insert(w.id)
                } else if (w.kind != .serve || serveTossedReady.contains(w.id)) && !actedContacts.contains(w.id) {
                    let sent = act(session, w)
                    if !sent.isEmpty {
                        inputs.append(contentsOf: sent)
                        let finishes = sent.contains {
                            switch $0.action {
                            case .tap, .release, .setTo, .dump, .block: true
                            default: false
                            }
                        }
                        if finishes { actedContacts.insert(w.id) }
                    }
                }
            }

            let events = session.step(inputs: inputs)

            // Drills must never drop into huddle, dispute, or matchOver.
            #expect(session.state.phase == .rally)

            for e in events {
                if case .window(let cid, let kind, let owner, let contactStep) = e, owner == session.human {
                    if kind == .serve && tossSentFor.contains(cid) {
                        serveTossedReady.insert(cid)
                    }
                    activeWindow = (cid, kind, contactStep)
                }
                if case .judged(let cid, _) = e, activeWindow?.id == cid {
                    activeWindow = nil
                }
            }

            if stopWhenComplete && session.status.isComplete { break }
        }
    }

    @Test("All 15 drills have valid specs and unique IDs")
    func allFifteenSpecsValid() {
        #expect(DrillID.all.count == 15)
        #expect(DrillID.curriculumOrder.count == 15)
        #expect(Set(DrillID.all).count == 15)
        #expect(Set(DrillID.curriculumOrder) == Set(DrillID.all))

        for id in DrillID.all {
            let spec = DrillSpec.spec(for: id)
            #expect(spec.id == id)
            #expect(!spec.name.isEmpty)
            #expect(!spec.goalLine.isEmpty)
            #expect(!spec.coachCue.isEmpty)
            #expect(spec.goalCount >= 4)
            #expect(spec.minPerfects <= spec.goalCount)
        }
    }

    @Test("Passing Basic and Pro complete with timed taps and support endless practice")
    func passingDrills() {
        var basic = DrillSession(id: DrillID(.passing, .basic))
        runDrill(&basic) { session, w in
            #expect(w.kind == .receive)
            guard session.state.step >= w.contactStep else { return [] }
            return [PlayerInput(human: session.human, tick: session.state.step, action: .tap(contact: w.id))]
        }
        #expect(basic.status.isComplete)
        #expect(basic.status.hasMastered)
        #expect(basic.status.repsCompleted == 5)
        #expect(basic.status.bestStreak == 5)

        // Continue practicing should dismiss isComplete and not re-open it on next rep.
        basic.continuePracticing()
        #expect(!basic.status.isComplete)
        #expect(basic.status.hasMastered)
        let before = basic.status.repsCompleted
        runDrill(&basic, maxSteps: 500, stopWhenComplete: false) { session, w in
            guard session.state.step >= w.contactStep else { return [] }
            return [PlayerInput(human: session.human, tick: session.state.step, action: .tap(contact: w.id))]
        }
        #expect(basic.status.repsCompleted > before)
        #expect(!basic.status.isComplete)

        // Pro Passing requires 5 PERFECT passes.
        var pro = DrillSession(id: DrillID(.passing, .pro))
        runDrill(&pro) { session, w in
            #expect(w.kind == .receive)
            guard session.state.step >= w.contactStep else { return [] }
            return [PlayerInput(human: session.human, tick: session.state.step, action: .tap(contact: w.id))]
        }
        #expect(pro.status.isComplete)
        #expect(pro.status.perfects >= 5)
    }

    @Test("Serving Basic, Club (all 3 shot types), and Pro (Target Sniper) complete cleanly")
    func servingDrills() {
        var basic = DrillSession(id: DrillID(.serving, .basic))
        runDrill(&basic) { session, w in
            #expect(w.kind == .serve)
            guard session.state.step >= w.contactStep else { return [] }
            return [PlayerInput(human: session.human, tick: session.state.step,
                                action: .release(contact: w.id, aim: nil, shot: .power))]
        }
        #expect(basic.status.isComplete)

        var club = DrillSession(id: DrillID(.serving, .club))
        let shots: [Shot] = [.power, .curveLeft, .float, .curveRight]
        var idx = 0
        runDrill(&club) { session, w in
            #expect(w.kind == .serve)
            guard session.state.step >= w.contactStep else { return [] }
            let shot = shots[idx % shots.count]
            idx += 1
            return [PlayerInput(human: session.human, tick: session.state.step,
                                action: .release(contact: w.id, aim: nil, shot: shot))]
        }
        #expect(club.status.isComplete)
        #expect(club.status.checkedSubs == ["topspin", "curve", "float"])

        var pro = DrillSession(id: DrillID(.serving, .pro))
        var intentionallyMissed = false
        runDrill(&pro) { session, w in
            #expect(w.kind == .serve)
            guard session.state.step >= w.contactStep else { return [] }
            let target = session.status.targetSpot!
            if !intentionallyMissed {
                intentionallyMissed = true
                let wrong = Vec2(x: target.x > 4.5 ? 1.5 : 8.0, z: target.z > 0 ? -3.5 : 3.5)
                return [PlayerInput(human: session.human, tick: session.state.step,
                                    action: .release(contact: w.id, aim: wrong, shot: .power))]
            }
            return [PlayerInput(human: session.human, tick: session.state.step,
                                action: .release(contact: w.id, aim: target, shot: .power))]
        }
        #expect(pro.status.isComplete)
        #expect(pro.status.repsAttempted >= 6)
        #expect(pro.status.perfects >= 2)
    }

    @Test("Setting Basic, Club (2 hitters), and Pro (aimed sets + legal setter dumps) complete")
    func settingDrills() {
        var basic = DrillSession(id: DrillID(.setting, .basic))
        runDrill(&basic) { session, w in
            #expect(w.kind == .set)
            guard session.state.step >= w.contactStep else { return [] }
            return [PlayerInput(human: session.human, tick: session.state.step, action: .tap(contact: w.id))]
        }
        #expect(basic.status.isComplete)

        var club = DrillSession(id: DrillID(.setting, .club))
        var setIdx = 0
        runDrill(&club) { session, w in
            #expect(w.kind == .set)
            guard session.state.step >= w.contactStep else { return [] }
            let hitters = Array(Set(AimPad.hitters(session.state, team: .home).values)).sorted { $0.index < $1.index }
            #expect(hitters.count >= 2)
            let hitter = hitters[setIdx % hitters.count]
            setIdx += 1
            return [PlayerInput(human: session.human, tick: session.state.step,
                                action: .setTo(contact: w.id, hitter: hitter))]
        }
        #expect(club.status.isComplete)
        #expect(club.status.checkedSubs == ["hitter1", "hitter2"])

        var pro = DrillSession(id: DrillID(.setting, .pro))
        var proRep = 0
        var sawCanDump = false
        runDrill(&pro) { session, w in
            #expect(w.kind == .set)
            if AimPad.canDump(session.state, contact: w.id) { sawCanDump = true }
            guard session.state.step >= w.contactStep else { return [] }
            proRep += 1
            if proRep <= 2 {
                let spot = AimPad.aim(.set, shot: .tip, .down, side: .home, session.state)?.spot
                return [PlayerInput(human: session.human, tick: session.state.step,
                                    action: .dump(contact: w.id, aim: spot))]
            }
            let hitter = AimPad.hitters(session.state, team: .home).values.first!
            return [PlayerInput(human: session.human, tick: session.state.step,
                                action: .setTo(contact: w.id, hitter: hitter))]
        }
        #expect(sawCanDump)
        #expect(pro.status.isComplete)
        #expect(pro.status.checkedSubs == ["sets", "dumps"])
    }

    @Test("Hitting Basic (open net), Club (shot variety), and Pro (kills vs block) work")
    func hittingDrills() {
        var basic = DrillSession(id: DrillID(.hitting, .basic))
        runDrill(&basic) { session, w in
            #expect(w.kind == .attack)
            guard session.state.step >= w.contactStep else { return [] }
            return [PlayerInput(human: session.human, tick: session.state.step,
                                action: .release(contact: w.id, aim: nil, shot: .power))]
        }
        #expect(basic.status.isComplete)

        var club = DrillSession(id: DrillID(.hitting, .club))
        let shots: [Shot] = [.power, .powerTip, .tip, .downBall]
        var idx = 0
        runDrill(&club) { session, w in
            #expect(w.kind == .attack)
            guard session.state.step >= w.contactStep else { return [] }
            let shot = shots[idx % shots.count]
            idx += 1
            return [PlayerInput(human: session.human, tick: session.state.step,
                                action: .release(contact: w.id, aim: nil, shot: shot))]
        }
        #expect(club.status.isComplete)
        #expect(club.status.checkedSubs.count >= 3)

        var pro = DrillSession(id: DrillID(.hitting, .pro))
        runDrill(&pro, maxSteps: 6000) { session, w in
            #expect(w.kind == .attack)
            guard session.state.step >= w.contactStep else { return [] }
            let dir: PadDirection = session.status.repNumber % 2 == 0 ? .upRight : .left
            let spot = AimPad.aim(.attack, shot: .power, dir, side: .home, session.state)?.spot
            return [PlayerInput(human: session.human, tick: session.state.step,
                                action: .release(contact: w.id, aim: spot, shot: .power))]
        }
        #expect(pro.status.repsAttempted >= 5)
    }

    @Test("Blocking Basic, Club (with read), and Pro open real block windows and judge reps")
    func blockingDrills() {
        // Basic Blocking
        var basic = DrillSession(id: DrillID(.blocking, .basic))
        runDrill(&basic) { session, w in
            #expect(w.kind == .block)
            let jumpStep = w.contactStep - Tuning.blockJumpTicks / 2
            guard session.state.step >= jumpStep else { return [] }
            return [PlayerInput(human: session.human, tick: session.state.step, action: .block(contact: w.id))]
        }
        #expect(basic.status.isComplete)

        var club = DrillSession(id: DrillID(.blocking, .club))
        var readSentFor: Set<Int> = []
        runDrill(&club) { session, w in
            #expect(w.kind == .block)
            var out: [PlayerInput] = []
            if !readSentFor.contains(session.status.repNumber) {
                if let hitter = AimPad.reads(session.state, against: .away).values.first {
                    out.append(PlayerInput(human: session.human, tick: session.state.step,
                                           action: .read(hitter: hitter)))
                    readSentFor.insert(session.status.repNumber)
                }
            }
            let jumpStep = w.contactStep - Tuning.blockJumpTicks / 2
            if session.state.step >= jumpStep {
                out.append(PlayerInput(human: session.human, tick: session.state.step, action: .block(contact: w.id)))
            }
            return out
        }
        #expect(club.status.isComplete)

        var pro = DrillSession(id: DrillID(.blocking, .pro))
        var proReadRep: Set<Int> = []
        runDrill(&pro, maxSteps: 6000) { session, w in
            #expect(w.kind == .block)
            var out: [PlayerInput] = []
            if !proReadRep.contains(session.status.repNumber),
               let attacker = session.state.pending?.athlete {
                out.append(PlayerInput(human: session.human, tick: session.state.step,
                                       action: .read(hitter: attacker)))
                proReadRep.insert(session.status.repNumber)
            }
            let jumpStep = w.contactStep - Tuning.blockJumpTicks / 2
            if session.state.step >= jumpStep {
                out.append(PlayerInput(human: session.human, tick: session.state.step, action: .block(contact: w.id)))
            }
            return out
        }
        #expect(pro.status.repsAttempted >= 5)
    }

    @Test("Every drill isolates the player with Coach and at most 1-2 drill partners")
    func isolatedDrillCasts() {
        for id in DrillID.all {
            var session = DrillSession(id: id)
            _ = session.step(inputs: [])
            let cast = session.status.cast
            #expect(cast.coach != nil, "\(id) should have Coach on court")

            switch (id.station, id.tier) {
            case (.passing, _):
                #expect(cast.visibleAthletes.count == 1, "\(id) should be just you + Coach")
                #expect(cast.homeTargetSpot != nil, "\(id) should show setter target")
            case (.serving, _):
                #expect(cast.visibleAthletes.count == 1, "\(id) should be just you + Coach")
            case (.setting, .basic):
                #expect(cast.visibleAthletes.count == 2, "\(id) should be you + 1 hitter + Coach")
                #expect(cast.activeHitters?.count == 1)
            case (.setting, .club), (.setting, .pro):
                #expect(cast.visibleAthletes.count == 3, "\(id) should be you + 2 hitters + Coach")
                #expect(cast.activeHitters?.count == 2)
            case (.hitting, .basic):
                #expect(cast.visibleAthletes.count == 1, "\(id) should be just you + Coach (open net)")
            case (.hitting, .club):
                #expect(cast.visibleAthletes.count == 2, "\(id) should be you + 1 blocker + Coach")
            case (.hitting, .pro):
                #expect(cast.visibleAthletes.count == 3, "\(id) should be you + 1 blocker + 1 digger + Coach")
            case (.blocking, .basic):
                #expect(cast.visibleAthletes.count == 2, "\(id) should be you + 1 hitter + Coach")
                #expect(cast.activeReads?.count == 1)
            case (.blocking, .club), (.blocking, .pro):
                #expect(cast.visibleAthletes.count == 3, "\(id) should be you + 2 hitters + Coach")
                #expect(cast.activeReads?.count == 2)
            }
        }
    }

    @Test("SlowTime clock stays synced across multiple reps so timing windows never drift")
    func multiRepSlowTimeSync() {
        for id in [DrillID(.passing, .basic), DrillID(.setting, .basic), DrillID(.hitting, .basic),
                   DrillID(.hitting, .pro), DrillID(.blocking, .basic), DrillID(.blocking, .club)] {
            var session = DrillSession(id: id)
            var windowsSeen = 0
            runDrill(&session, maxSteps: 4000) { s, w in
                let actStep = w.kind == .block ? w.contactStep - Tuning.blockJumpTicks / 2 : w.contactStep
                if s.state.step == actStep {
                    windowsSeen += 1
                }
                // The contact step must never open in the past (would happen if SlowTime.past were wiped).
                #expect(w.contactStep >= s.state.step - 20, "\(id) rep \(s.status.repNumber): window opened in past")
                guard s.state.step >= actStep else { return [] }
                switch w.kind {
                case .receive:
                    return [PlayerInput(human: s.human, tick: s.state.step, action: .tap(contact: w.id))]
                case .set:
                    return [PlayerInput(human: s.human, tick: s.state.step, action: .tap(contact: w.id))]
                case .attack:
                    let spot = AimPad.aim(.attack, shot: .power, .upRight, side: .home, s.state)?.spot
                    return [PlayerInput(human: s.human, tick: s.state.step,
                                        action: .release(contact: w.id, aim: spot, shot: .power))]
                case .block:
                    var out: [PlayerInput] = []
                    if let hitter = s.status.cast.activeReads?.first {
                        out.append(PlayerInput(human: s.human, tick: s.state.step, action: .read(hitter: hitter)))
                    }
                    out.append(PlayerInput(human: s.human, tick: s.state.step, action: .block(contact: w.id)))
                    return out
                default:
                    return []
                }
            }
            #expect(windowsSeen >= 4, "\(id) should present timely windows on every rep")
            #expect(session.status.perfects >= 3, "\(id) should grade PERFECT across reps, got \(session.status.perfects)")
        }
    }
}
