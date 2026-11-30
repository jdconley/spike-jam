import SpikeCore

/// The words volleyball players shout for a big play (thumb controls spec §3, "The words").
enum BigPlayWords {
    static func words(_ k: BigPlay.Kind) -> [String] {
        switch k {
        case .kill: ["KILL!", "THUMP!", "BANG!"]
        case .bounce: ["BOUNCE!", "BOUNCETOWN!"]
        case .tipKill: ["TIP!", "DINK!"]
        case .rollKill: ["ROLL SHOT!"]
        case .toolKill: ["TOOL!", "WIPE!", "SWIPE!"]
        case .dumpKill: ["DUMP!"]
        case .stuff: ["ROOF!", "STUFF!", "HOUSE!"]
        case .blockTouch: ["TOUCH!"]
        case .ace: ["ACE!"]
        case .campfireAce: [campfire, "SEAM!"]
        case .dig: ["DIG!", "EASY!"]
        case .pancake: [pancake]
        case .butter: ["BUTTER!", "NECTAR!", "SAUCE!", "SMOOTHIE!"]
        }
    }

    static let campfire = "CAMPFIRE!"
    static let pancake = "PANCAKE!"
    /// A perfect pass: a quick flash by the passer, and no slow motion.
    static let dime = "DIME!"

    /// The word for `p`, the same on every phone.
    static func word(_ p: BigPlay) -> String {
        let words = words(p.kind)
        return words[p.wordRoll % words.count]
    }
}
