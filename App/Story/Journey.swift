import Observation
import SpikeCore

/// The way through the story: which scene, match or room comes next. It decides, and the views show it.
@MainActor
@Observable
final class Journey {
    enum Step: Equatable {
        case scene(Script.ID)
        case locker
        /// Home. `arriving` is a chapter just finished, whose banner comes down.
        case clubhouse(arriving: Mission.ID? = nil)
        case match(Mission.ID)
        /// `first`: it finished the chapter.
        case debrief(Outcome, first: Bool)

        var isMatch: Bool { if case .match = self { true } else { false } }
    }

    let progress: SeasonProgress
    private(set) var step: Step
    /// A new number makes a new match.
    private(set) var attempt = 0

    init(progress: SeasonProgress, step: Step? = nil) {
        self.progress = progress
        self.step = step ?? Self.opening(progress)
    }

    private static func opening(_ p: SeasonProgress) -> Step { p.hero == nil ? .scene(.prologue) : .clubhouse() }

    /// From the top, or wherever you'd got to.
    func begin() { step = Self.opening(progress) }

    var hero: Hero { progress.hero ?? Hero() }

    func sceneEnded() {
        guard case .scene(let id) = step else { return }
        switch id {
        case .prologue: step = .locker
        case .intro(let m): start(m)
        case .outro(let m): step = .clubhouse(arriving: m)
        }
    }

    /// The jersey's on. The first time, straight to practice.
    func dressed(as hero: Hero) {
        progress.hero = hero
        step = progress.completedCount == 0 ? .scene(.intro(.walkOn)) : .clubhouse()
    }

    func changeJersey() { step = .locker }

    /// Plays a chapter: with its scene, unless you've just seen it lose.
    func play(_ id: Mission.ID) {
        guard progress.isOpen(id) else { return }
        if progress.losses(id) > 0 { start(id) } else { step = .scene(.intro(id)) }
    }

    private func start(_ id: Mission.ID) {
        attempt += 1
        step = .match(id)
    }

    func finished(_ o: Outcome) {
        guard case .match(o.mission) = step else { return }
        step = .debrief(o, first: progress.finish(o))
    }

    func debriefed() {
        guard case .debrief(let o, let first) = step else { return }
        step = first ? .scene(.outro(o.mission)) : .clubhouse()
    }

    func tryAgain() {
        guard case .debrief(let o, _) = step else { return }
        start(o.mission)
    }

    /// Out of a match before it's over, or anywhere else, home.
    func goHome() { step = progress.hero == nil ? .scene(.prologue) : .clubhouse() }
}
