import Foundation
import SpikeArt
import SpikeCore

/// The argument with the referee (SpikeCore's `Dispute`), as a script: who says what, when, and
/// with which cartoon gesture. Pure: everything comes from the dispute (its number, its random
/// bits and its start tick), so every phone plays the same scene at the same moment.
///
/// Kid-safe: the cursing is grawlix ("#@$%&!") under a censor bleep; nothing mean about anyone.
enum Argument {
    enum Speaker: Equatable, Sendable {
        /// The player who stormed over.
        case player
        /// A teammate who came along (or, without one, a line judge).
        case teammate
        /// The first referee, up on the stand.
        case referee
        case secondReferee
        case lineJudge
    }

    /// One bubble and what everyone does while it's up.
    struct Beat: Equatable, Sendable {
        var speaker: Speaker
        var text: String
        /// Seconds from the scene's start.
        var start: Double
        var end: Double
        var playerPose: Pose
        var refPose: OfficialPose
        /// The referee whistles as it starts (the yellow card).
        var whistle = false
        /// The crowd goes "ooooh" (the yellow card).
        var ooh = false
        /// The player kicks the floor (storming off): a squeak.
        var kick = false

        /// Has fake cursing in it: it gets the censor bleep.
        var isGrawlix: Bool { text.filter { "#@$%&*".contains($0) }.count >= 3 }
    }

    /// Seconds the player takes to storm over before the first bubble.
    static let walkOver = 1.6
    /// The scene ends this far before SpikeCore's `disputeSeconds`.
    static let tail = 0.4

    // MARK: Lines

    /// The opener, by what was argued: each a few variants.
    static func openers(_ call: Dispute.Call) -> [String] {
        switch call {
        case .line: ["THAT WAS IN BY A MILE!", "I could see the chalk fly!", "It KISSED the line! Kissed it!"]
        case .touched: ["I never touched it! Not even a fingernail!", "Clean miss, ref! CLEAN!", "My pinky has an alibi!"]
        case .net: ["That never touched the net!", "The net sneezed! That's not a fault!", "It barely whispered to the tape!"]
        }
    }

    /// A line in a script; `{n}` is the player's number.
    struct Line: Equatable, Sendable {
        var speaker: Speaker
        var variants: [String]
        var playerPose: Pose = .armWave
        var refPose: OfficialPose = .fingerWag
    }

    /// The scripts after the opener: a different one for each dispute of a match.
    static let scripts: [[Line]] = [
        // The glasses.
        [Line(speaker: .referee, variants: ["Rules are rules, #{n}.", "The call stands, #{n}."], playerPose: .stomp),
         Line(speaker: .player, variants: ["#@$%&! Did you leave your glasses in the car?!", "?!@#*! Are those glasses or GOGGLES?!"],
              playerPose: .stomp),
         Line(speaker: .referee, variants: ["I've reffed 400 matches.", "Twenty years. Perfect eyesight."], refPose: .pointEyes),
         Line(speaker: .player, variants: ["And you missed 399 of them!", "Twenty years of WRONG!"], playerPose: .armWave),
         Line(speaker: .referee, variants: ["Make it 401.", "Twenty years and one day."], refPose: .fingerWag)],
        // The replay.
        [Line(speaker: .referee, variants: ["I saw what I saw.", "I know what I saw."], refPose: .pointEyes),
         Line(speaker: .player, variants: ["Then you saw it WRONG! ?!@#*", "Then your eyes need a timeout! #@$%!"],
              playerPose: .pointDown),
         Line(speaker: .referee, variants: ["There's no replay in this gym.", "No replay. No refunds."]),
         Line(speaker: .player, variants: ["Is there a REFEREE in this gym?!", "Is there a BRAIN in this gym?! #@&%!"],
              playerPose: .handsOnHead),
         Line(speaker: .referee, variants: ["Cute. Back to your spot.", "Very funny. Go on."])],
        // Mom.
        [Line(speaker: .referee, variants: ["The call stands.", "It's out, #{n}."], refPose: .pointEyes),
         Line(speaker: .player, variants: ["My MOM could see that from the parking lot!", "My GRANDMA could see that from the bus!"],
              playerPose: .pointDown),
         Line(speaker: .teammate, variants: ["She IS in the parking lot.", "She's on the bus right now."], playerPose: .handsOnHead),
         Line(speaker: .referee, variants: ["Then she can watch from there.", "Tell her I said hi."], refPose: .fingerWag),
         Line(speaker: .player, variants: ["#$%&@!!", "?!#@*&!!"], playerPose: .stomp)],
        // Physics.
        [Line(speaker: .referee, variants: ["Out is out.", "The ball doesn't lie."]),
         Line(speaker: .player, variants: ["That breaks the LAWS OF PHYSICS!", "Science says NO! Look it up!"], playerPose: .armWave),
         Line(speaker: .referee, variants: ["So does your jump serve.", "I got a B in science."], refPose: .pointEyes),
         Line(speaker: .player, variants: ["Oh, it's PERSONAL now?! #@&%!", "A B?! A B?!! #@$%!"], playerPose: .stomp),
         Line(speaker: .referee, variants: ["Strictly professional.", "Strictly by the book."], refPose: .fingerWag)],
        // The line judge.
        [Line(speaker: .referee, variants: ["My line judge had it.", "Ask my line judge."], refPose: .pointEyes),
         Line(speaker: .lineJudge, variants: ["Had it. Saw it. Loved it.", "Crystal clear. Like a window."]),
         Line(speaker: .player, variants: ["They were looking at their SNACK! ?!#@", "They were TYING THEIR SHOE! #@$%!"],
              playerPose: .pointDown),
         Line(speaker: .referee, variants: ["It was a granola bar. Very healthy.", "Double knots. Very safe."]),
         Line(speaker: .player, variants: ["UNBELIEVABLE!", "I can't BELIEVE this!"], playerPose: .handsOnHead)],
        // Deep breaths.
        [Line(speaker: .referee, variants: ["Deep breaths, #{n}.", "Easy there, #{n}."], refPose: .fingerWag),
         Line(speaker: .player, variants: ["I AM BREATHING! #@$%&!", "I'M CALM! I'M SO CALM! ?!@#*"], playerPose: .stomp),
         Line(speaker: .referee, variants: ["Breathe quieter.", "Calm it down a notch."]),
         Line(speaker: .secondReferee, variants: ["They're not wrong.", "Can confirm. Very loud."]),
         Line(speaker: .player, variants: ["Whose side are you ON?!", "Not YOU too!"], playerPose: .handsOnHead)],
    ]

    /// The last lines, by how it ends.
    static func ending(_ e: Dispute.Ending) -> [Line] {
        switch e {
        case .holdsFirm:
            [Line(speaker: .referee, variants: ["Play on.", "Next point. Go."], refPose: .fingerWag),
             Line(speaker: .player, variants: ["...fine.", "This isn't over..."], playerPose: .handsOnHead)]
        case .yellowCard:
            [Line(speaker: .referee, variants: ["That's a warning, #{n}.", "Yellow. Last warning."], refPose: .yellowCard),
             Line(speaker: .player, variants: ["A YELLOW?! For FEELINGS?!", "A CARD?! I was being POLITE!"], playerPose: .handsOnHead)]
        case .stormsOff:
            [Line(speaker: .referee, variants: ["Are we done?", "Anything else?"], refPose: .pointEyes),
             Line(speaker: .player, variants: ["FINE! I'll win the next one ANYWAY!", "HMPH! #@$%! I'm OUTTA here!"],
                  playerPose: .kick)]
        }
    }

    /// The script for the match's `number`th dispute: a different one each time, in an order the
    /// seed shuffles.
    static func scriptIndex(number: Int, seed: UInt64) -> Int {
        (number + Int(seed % UInt64(scripts.count))) % scripts.count
    }

    /// The scene for `d`, for a player wearing `jersey`, in a match with `seed`.
    static func beats(for d: Dispute, jersey: Int, seed: UInt64) -> [Beat] {
        var bits = d.roll
        func pick(_ variants: [String]) -> String {
            let v = variants[Int((bits >> 13) % UInt32(variants.count))]
            bits = bits &* 1_103_515_245 &+ 12_345
            return v.replacingOccurrences(of: "{n}", with: "\(jersey)")
        }
        var lines = [Line(speaker: .player, variants: openers(d.call), playerPose: d.call == .line ? .pointDown : .armWave)]
        lines += scripts[scriptIndex(number: d.number, seed: seed)]
        lines += ending(d.ending)
        let span = (Tuning.disputeSeconds - walkOver - tail) / Double(lines.count)
        var out: [Beat] = []
        for (i, line) in lines.enumerated() {
            let start = walkOver + Double(i) * span
            var beat = Beat(speaker: line.speaker, text: pick(line.variants), start: start, end: start + span,
                            playerPose: line.playerPose, refPose: line.refPose)
            if line.refPose == .yellowCard {
                beat.whistle = true
                beat.ooh = true
            }
            if line.playerPose == .kick { beat.kick = true }
            out.append(beat)
        }
        return out
    }

    /// The beat up at `seconds` into the scene.
    static func beat(_ beats: [Beat], at seconds: Double) -> Beat? {
        beats.last { $0.start <= seconds && seconds < $0.end }
    }

    /// Who says it, on the court: the teammate line falls to a line judge when nobody came along.
    static func official(for speaker: Speaker, hasTeammate: Bool) -> Officiating.Official? {
        switch speaker {
        case .referee: .first
        case .secondReferee: .second
        case .lineJudge: .lineA
        case .teammate: hasTeammate ? nil : .lineA
        case .player: nil
        }
    }
}
