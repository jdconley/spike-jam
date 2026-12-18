import SpikeArt
import SpikeCore
import SwiftUI
import simd

/// Who's talking.
enum Speaker: String, Sendable {
    case narrator, coach, pip, sloane

    var name: String {
        switch self {
        case .narrator: ""
        case .coach: "COACH BIRDIE"
        case .pip: "PIP"
        case .sloane: "SLOANE"
        }
    }

    var color: Color {
        switch self {
        case .narrator: .white
        case .coach: .white
        case .pip: HUDStyle.pink
        case .sloane: HUDStyle.mint
        }
    }

    /// Everyone babbles, like a cartoon. The narrator doesn't.
    var voice: Sounds.Voice? {
        switch self {
        case .narrator: nil
        case .coach: .referee
        case .pip: .player
        case .sloane: .teammate
        }
    }

    var actor: Actor? {
        switch self {
        case .narrator: nil
        case .coach: .coach
        case .pip: .pip
        case .sloane: .sloane
        }
    }
}

struct Line: Hashable, Sendable {
    var speaker: Speaker
    /// `#` stands for your jersey number.
    var text: String

    init(_ speaker: Speaker, _ text: String) {
        self.speaker = speaker
        self.text = text
    }

    func text(for hero: Hero?) -> String { text.replacingOccurrences(of: "#", with: "\(hero?.number ?? 7)") }
}

/// Everyone who can be on the story's stage.
enum Actor: Hashable, Sendable, CaseIterable {
    case hero, pip, coach, sloane, mate1, mate2, rival1, rival2
}

/// What someone's doing.
enum Act: Equatable, Sendable {
    case idle, talk, crossed, mop, cheer, despair, ready
    /// A volleyball on the left palm.
    case holdBall
}

/// Where someone stands, in court coordinates (x toward the net, z toward the near sideline).
struct Mark: Equatable, Sendable {
    var at: SIMD2<Float>
    var look: Look
    var act: Act = .idle
    /// They walk on from here.
    var from: SIMD2<Float>?

    enum Look: Equatable, Sendable {
        case actor(Actor), spot(SIMD2<Float>), camera
    }
}

/// How a beat is framed. The camera always creeps a little, and always stays on the near side.
enum Framing: Equatable, Sendable {
    case close(Actor)
    /// From the floor, looking up at them.
    case low(Actor)
    case two(Actor, Actor)
    case wide
    /// The whole dark gym, from the door.
    case gym
    /// Beside the net, for a swing.
    case net
    case fixed(CameraShot, CameraShot)
}

/// How the gym is lit, and who's in the stands.
enum Lighting: Equatable, Sendable {
    /// One lamp, on you.
    case dark
    /// The lights just came on over empty stands.
    case lit
    /// Early morning: long light, nobody here.
    case dawn
    /// A match night, the stands filled this far (0...4).
    case night(Int)
    /// Day, like the matches.
    case day(Int)

    var crowd: Int {
        switch self {
        case .dark, .lit, .dawn: 0
        case .night(let n), .day(let n): n
        }
    }

    /// The gloom over everything, and how much of it.
    var shade: (color: Color, amount: Double) {
        switch self {
        case .dark: (Color(red: 0.01, green: 0.012, blue: 0.07), 0.93)
        case .lit: (HUDStyle.navy, 0.16)
        case .dawn: (Color(red: 0.95, green: 0.45, blue: 0.25), 0.16)
        case .night: (HUDStyle.navy, 0.22)
        case .day: (HUDStyle.navy, 0.08)
        }
    }

    var sky: SIMD3<Float> {
        switch self {
        case .dark: [0.01, 0.012, 0.05]
        case .lit, .night: Palette.navy
        case .dawn: [1, 0.66, 0.48]
        case .day: ArtStyle.placeholder.background
        }
    }

    var isOutdoors: Bool { if case .day = self { true } else { false } }
}

/// Big words over the picture.
enum Card: Equatable, Sendable {
    /// Where and when.
    case place(String, String)
    case title
    case unlocked
    case champion
}

/// One moment of a scene: a shot, and maybe a line. What's not said stays as it was.
struct Beat: Equatable, Sendable {
    enum Play: Equatable, Sendable {
        /// You toss and hit, with time stopping for you on green.
        case firstSwing
        /// You toss and hit, for real.
        case swing
    }

    var line: Line?
    var shot: Framing
    var marks: [Actor: Mark] = [:]
    var light: Lighting?
    var card: Card?
    var play: Play?
    var cues: [Sounds.Cue] = []
    /// How long it stays, without a line to read.
    var seconds = 2.6
    var confetti = false

    static func say(_ speaker: Speaker, _ text: String, _ shot: Framing? = nil, _ marks: [Actor: Mark] = [:],
                    light: Lighting? = nil, cues: [Sounds.Cue] = []) -> Beat {
        Beat(line: Line(speaker, text), shot: shot ?? speaker.actor.map { .close($0) } ?? .wide, marks: marks, light: light, cues: cues)
    }

    static func show(_ shot: Framing, _ marks: [Actor: Mark] = [:], light: Lighting? = nil, card: Card? = nil,
                     cues: [Sounds.Cue] = [], seconds: Double = 2.6, confetti: Bool = false) -> Beat {
        Beat(shot: shot, marks: marks, light: light, card: card, cues: cues, seconds: seconds, confetti: confetti)
    }
}

/// A scene, played beat by beat. A tap hurries it and SKIP ends it.
struct Script: Equatable, Sendable {
    enum ID: Equatable, Hashable, Sendable {
        case prologue, intro(Mission.ID), outro(Mission.ID)
    }

    var id: ID
    var music: Soundtrack.Loop
    var beats: [Beat]

    // The usual places: you and whoever you're talking to, a couple of meters back from the net.
    private static let you = Mark(at: [-4.1, 0.9], look: .actor(.coach))
    private static let youToPip = Mark(at: [-4.1, 0.9], look: .actor(.pip))
    private static let coach = Mark(at: [-2.5, 0.5], look: .actor(.hero), act: .crossed)
    private static let pip = Mark(at: [-5.6, 0.3], look: .actor(.hero))
    private static let sloane = Mark(at: [-2.3, 0.8], look: .actor(.hero), act: .crossed)
    private static let youToSloane = Mark(at: [-4.1, 0.9], look: .actor(.sloane))

    private static func doing(_ m: Mark, _ act: Act, from: SIMD2<Float>? = nil) -> Mark {
        var m = m
        m.act = act
        m.from = from
        return m
    }

    private static func opening(_ id: Mission.ID, _ light: Lighting, _ marks: [Actor: Mark],
                                shot: Framing = .gym, cues: [Sounds.Cue] = []) -> Beat {
        let m = Mission(id)
        return .show(shot, marks, light: light, card: .place("CHAPTER \(id.number) · \(m.title)", m.place), cues: cues, seconds: 3)
    }

    static let prologue = Script(id: .prologue, music: .night, beats: [
        .show(.gym, [.hero: Mark(at: [-4.6, 0.6], look: .spot([-1, 2.5]), act: .mop)], light: .dark,
              card: .place("THE OLD GYM", "10:47 PM"), seconds: 3.6),
        .say(.narrator, "Everyone went home.", .low(.hero)),
        .say(.narrator, "You stayed.", .close(.hero), [.hero: Mark(at: [-4.6, 0.6], look: .spot([0, 0.6]), act: .holdBall)]),
        Beat(shot: .net, play: .firstSwing),
        .show(.fixed(CameraShot(position: [-5.6, 1.0, 7.4], target: [-2.4, 2.35, 0], fov: 46), CameraShot(position: [-5.1, 0.9, 6.9], target: [-2.4, 2.3, 0], fov: 46)),
              [.hero: Mark(at: [-1.75, 0.6], look: .spot([6, -1.4]))], light: .lit, card: .title, cues: [.boom, .crowd(level: 0.2)], seconds: 3.4),
        .say(.coach, "…How long have you been able to do THAT?", .close(.coach),
             [.hero: Mark(at: [-4.1, 0.9], look: .actor(.coach), act: .idle), .coach: doing(Mark(at: [-6.4, 0.3], look: .actor(.hero)), .talk, from: [-9.5, 0.2])]),
        .say(.coach, "Do it again. Nobody's stopping time for you now.", .two(.coach, .hero)),
        Beat(shot: .net, play: .swing),
        .say(.coach, "Nine years I've coached the Flamingos. Nine years, dead last.", .close(.coach),
             [.hero: Mark(at: [-4.1, 0.9], look: .actor(.coach)), .coach: Mark(at: [-2.5, 0.5], look: .actor(.hero), act: .crossed)]),
        .say(.coach, "Put down the mop, kid. What number do you want?", .two(.hero, .coach), [.coach: doing(coach, .talk)]),
    ])

    static func intro(_ id: Mission.ID) -> Script {
        let beats: [Beat] = switch id {
        case .walkOn: [
            opening(id, .lit, [.hero: youToPip, .pip: pip, .coach: coach, .mate1: Mark(at: [-7.2, -2], look: .actor(.mate2), act: .ready),
                               .mate2: Mark(at: [-2.2, -2.6], look: .actor(.mate1), act: .ready)], cues: [.whistle(.rallyEnd)]),
            .say(.pip, "Wait. You're the MOP kid!", nil, [.pip: doing(pip, .talk, from: [-9, -1])]),
            .say(.coach, "Pip, our setter. Pip sets it. You hit it.", .two(.coach, .hero), [.hero: you, .coach: doing(coach, .talk)]),
            .say(.pip, "And then we WIN something. First time for everything!", nil, [.pip: doing(pip, .cheer)]),
            .say(.coach, "Forget the rest. The ring closes. It goes GREEN. You tap."),
        ]
        case .heatCheck: [
            opening(id, .night(1), [.hero: youToPip, .pip: doing(pip, .talk), .coach: coach], cues: [.crowd(level: 0.35)]),
            .say(.pip, "Don't look, but there are FOURTEEN people here. That's a record."),
            .say(.coach, "One clean touch is luck. Four in a row is a player.", nil, [.hero: you]),
            .say(.coach, "Find the rhythm. Don't let go of it.", .two(.coach, .hero)),
        ]
        case .nightGame: [
            opening(id, .night(3), [.hero: youToSloane, .sloane: doing(sloane, .crossed, from: [1.5, 0.8]), .pip: pip,
                                    .rival1: Mark(at: [2.2, -1.6], look: .actor(.hero), act: .crossed),
                                    .rival2: Mark(at: [3.4, 1.8], look: .actor(.hero), act: .crossed)], cues: [.crowd(level: 0.8)]),
            .say(.sloane, "You're the mop. I heard about you.", .low(.sloane)),
            .say(.sloane, "Forty-one straight wins. Try to enjoy it.", .two(.sloane, .hero)),
            .say(.pip, "Okay, I'm scared. Are you scared? I'm scared.", nil, [.hero: youToPip, .pip: doing(pip, .despair)]),
            .say(.coach, "They're quicker. The green isn't. Same ring. Same thumb.", .close(.coach), [.hero: you, .coach: doing(Mark(at: [-3.0, 2.0], look: .actor(.hero)), .talk)]),
        ]
        case .theServe: [
            opening(id, .dawn, [.hero: you, .coach: doing(coach, .holdBall)]),
            .say(.coach, "So far you've tapped. Today you HOLD.", nil, [.coach: doing(coach, .talk)]),
            .say(.coach, "Right thumb down, the ball goes up. Let go on green."),
            .say(.coach, "Push that thumb while you hold, and the ball starts listening to you.", .two(.coach, .hero)),
        ]
        case .theAim: [
            opening(id, .dawn, [.hero: you, .coach: coach, .pip: doing(pip, .ready)]),
            .say(.coach, "Meet your left thumb. It's been asleep all season.", nil, [.coach: doing(coach, .talk)]),
            .say(.coach, "Point it at the hitter you want. Then time the right one."),
            .say(.pip, "I get to HIT? I've waited my whole life for this.", nil, [.hero: youToPip, .pip: doing(pip, .cheer)]),
        ]
        case .theArsenal: [
            opening(id, .dawn, [.hero: you, .coach: doing(coach, .holdBall)]),
            .say(.coach, "Same windup, every time. Four different endings.", nil, [.coach: doing(coach, .talk)]),
            .say(.coach, "Straight through them. Over them. In front of them. Around them."),
            .say(.coach, "Blockers guess. You decide.", .low(.coach), [.coach: coach]),
        ]
        case .firstStart: [
            opening(id, .night(3), [.hero: youToPip, .pip: doing(pip, .talk), .coach: coach], cues: [.crowd(level: 0.7)]),
            .say(.pip, "Two HUNDRED people. Somebody made a sign. It just says MOP."),
            .say(.coach, "No more training wheels. You aim, you choose, you time it.", nil, [.hero: you, .coach: doing(coach, .talk)]),
            .say(.coach, "Two thumbs. Nobody gave you that. Go use it.", .two(.coach, .hero)),
        ]
        case .theJam: [
            opening(id, .night(4), [.hero: youToSloane, .sloane: sloane, .rival1: Mark(at: [2.2, -1.6], look: .actor(.hero), act: .crossed),
                                           .rival2: Mark(at: [3.4, 1.8], look: .actor(.hero), act: .crossed)], shot: .wide, cues: [.crowd(level: 1), .boom]),
            .say(.sloane, "Two thumbs now. I noticed.", .low(.sloane)),
            .say(.sloane, "Good. I don't want an excuse when this is over.", .two(.sloane, .hero)),
            .say(.coach, "First night I saw you, you hit one ball in the dark. Nobody clapped.", .close(.coach),
                 [.sloane: Mark(at: [3.6, 0.2], look: .actor(.hero), act: .ready), .hero: you, .coach: coach]),
            .say(.coach, "Listen to them now.", .low(.hero), [.hero: Mark(at: [-4.1, 0.9], look: .spot([0, 0.9]), act: .ready)],
                 cues: [.crowd(level: 1)]),
        ]
        }
        let music: Soundtrack.Loop = switch id {
        case .theServe, .theAim, .theArsenal: .night
        case .nightGame, .theJam: .showdown
        default: .stomp
        }
        return Script(id: .intro(id), music: music, beats: beats)
    }

    /// What a finished chapter leads to.
    static func outro(_ id: Mission.ID) -> Script {
        let cheering: [Actor: Mark] = [.hero: doing(youToPip, .cheer), .pip: doing(pip, .cheer), .coach: coach]
        let beats: [Beat] = switch id {
        case .walkOn: [
            .say(.pip, "You didn't even throw up! I threw up at MY first practice.", nil, cheering, light: .lit),
            .say(.coach, "Quick hands. Friday there'll be people watching. Maybe nine of them.", nil, [.hero: you]),
        ]
        case .heatCheck: [
            .say(.pip, "They turned on the POPCORN MACHINE. Do you know what that MEANS?", nil, cheering, light: .night(2), cues: [.crowd(level: 0.6)]),
            .say(.sloane, "So this is who everyone's talking about.", .low(.sloane),
                 [.hero: youToSloane, .sloane: doing(sloane, .crossed, from: [1.2, 0.8]), .coach: Mark(at: [-7, -1], look: .actor(.hero), act: .crossed)]),
            .say(.sloane, "Sloane. Mint Condition. We don't lose. See you Saturday.", .two(.sloane, .hero)),
        ]
        case .nightGame: [
            .show(.wide, [.hero: doing(youToPip, .cheer), .pip: doing(pip, .cheer), .coach: coach, .mate1: Mark(at: [-5.4, -1.6], look: .actor(.hero), act: .cheer),
                          .mate2: Mark(at: [-3, -1.4], look: .actor(.hero), act: .cheer)], light: .night(4), cues: [.crowd(level: 1), .boom], confetti: true),
            .say(.sloane, "Forty-one and ONE. Fine.", .low(.sloane), [.hero: youToSloane, .sloane: sloane, .coach: Mark(at: [-7, -1], look: .actor(.hero), act: .crossed)]),
            .say(.sloane, "But that was one-thumb volleyball.", nil, [.sloane: doing(sloane, .talk)]),
            .say(.sloane, "At the Jam you aim. You spin it. You pick your shot. Can you do any of that?", .two(.sloane, .hero)),
            .say(.coach, "Gym opens at six. Bring both thumbs.", .close(.coach), [.hero: you, .coach: doing(Mark(at: [-5.8, 0.5], look: .actor(.hero)), .crossed),
                                                                                .pip: Mark(at: [-7.4, -0.8], look: .actor(.hero), act: .despair)]),
            .show(.low(.hero), [.hero: Mark(at: [-4.1, 0.9], look: .camera)], card: .unlocked, cues: [.combo(6), .boom], seconds: 4),
        ]
        case .theServe: [
            .say(.coach, "Hear that? That's a serve that MEANS it.", nil, [.hero: you, .coach: doing(coach, .talk)], light: .dawn),
            .say(.coach, "One thumb's awake. Let's go get the other one.", .two(.coach, .hero)),
        ]
        case .theAim: [
            .say(.pip, "You looked left and went right. I fell OVER.", nil, cheering, light: .dawn),
            .say(.coach, "Now you're not just playing the ball. You're running the team.", nil, [.hero: you]),
        ]
        case .theArsenal: [
            .say(.coach, "That's the whole toolbox. I've got nothing left to teach you.", nil, [.hero: you, .coach: doing(coach, .talk)], light: .day(0)),
            .say(.sloane, "…Huh.", .low(.sloane), [.hero: youToSloane, .sloane: Mark(at: [2.2, 0.4], look: .actor(.hero), act: .crossed), .coach: Mark(at: [-5.8, 0.1], look: .actor(.sloane), act: .crossed)]),
            .say(.pip, "How long has SLOANE been standing there?!", nil, [.pip: Mark(at: [-5.4, 1.8], look: .actor(.sloane), act: .despair)]),
        ]
        case .firstStart: [
            .show(.wide, cheering.merging([.mate1: Mark(at: [-5.4, -1.6], look: .actor(.hero), act: .cheer)]) { $1 }, light: .night(4),
                  cues: [.crowd(level: 1), .boom], confetti: true),
            .say(.coach, "I've had an order form for a banner in my desk for nine years.", nil, [.hero: you]),
            .say(.coach, "One more match, and I get to fill it out.", .two(.coach, .hero)),
        ]
        case .theJam: [
            .show(.wide, [.hero: doing(youToPip, .cheer), .pip: doing(pip, .cheer), .coach: doing(coach, .cheer), .mate1: Mark(at: [-5.4, -1.6], look: .actor(.hero), act: .cheer),
                          .mate2: Mark(at: [-3, -1.4], look: .actor(.hero), act: .cheer)], light: .night(4), card: .champion,
                  cues: [.crowd(level: 1), .boom, .whistle(.matchEnd)], seconds: 4.4, confetti: true),
            .say(.sloane, "…Good game, number #.", .two(.sloane, .hero), [.hero: youToSloane, .sloane: doing(sloane, .idle), .coach: Mark(at: [-7, -1], look: .actor(.hero), act: .cheer)]),
            .say(.pip, "WE'RE GOING TO NEED SO MUCH MORE POPCORN!", .close(.pip), [.hero: youToPip], cues: [.crowd(level: 1)]),
            .say(.coach, "Somebody get a ladder. We're hanging number # from the roof.", .close(.coach), [.hero: you, .coach: doing(coach, .talk), .sloane: Mark(at: [4, -1], look: .actor(.hero))]),
            .show(.gym, [.hero: Mark(at: [-4.6, 0.6], look: .spot([-1, 2.5]), act: .holdBall), .pip: offstage, .coach: offstage, .sloane: offstage,
                         .mate1: offstage, .mate2: offstage], light: .dark, card: .place("THE OLD GYM", "10:47 PM"), seconds: 3.6),
            .say(.narrator, "Everyone went home.", .low(.hero)),
            .say(.narrator, "You stayed.", .close(.hero)),
        ]
        }
        let music: Soundtrack.Loop = switch id {
        case .theServe, .theAim: .night
        case .heatCheck: .showdown
        default: .stomp
        }
        return Script(id: .outro(id), music: music, beats: beats)
    }

    /// Gone home.
    static let offstage = Mark(at: [0, 60], look: .camera)
}
