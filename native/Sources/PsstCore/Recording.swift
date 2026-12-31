import Foundation

/// A dictation that is read while it is spoken.
///
/// The voice service takes only whole recordings. So the sound so far goes to it again and again, and every answer
/// takes the place of the one before. Nothing here knows the time: sound is measured in bytes.
public struct Recording {
    /// One channel of 16-bit samples, 16 000 a second.
    public static let rate = 16_000
    public static let second = rate * 2
    /// How often the service is asked, and how much it gets to hear again.
    public struct Pace: Sendable {
        /// A pause in which the last words are read without waiting for an older answer.
        let pause: Int
        /// A pause that lasts so long is read once more. After fluent speech nobody knows how quiet the room is, and a last word in
        /// a falling voice is taken for silence. Nil: such a question costs too much.
        let again: Int?
        /// After so much sound the next longer pause makes its words final. Read again and again, a long recording takes
        /// ever more time, while a short piece of it on its own is misheard. From `longer` on, any pause will do, and
        /// someone who makes none is cut short at `longest`, at the quietest moment of the last `lookback`.
        let long: Int, longer: Int, longest: Int
        /// Less new sound is not worth a question while somebody is speaking.
        let least: Int
        /// After so much of it the next question does not wait for the answer before.
        let often: Int, mostWaiting: Int
        /// The words come while they are spoken.
        public static let quick = Pace(pause: second * 35 / 100, again: second * 9 / 10, long: 20 * second, longer: 28 * second, longest: 40 * second, least: 0, often: second * 4 / 10, mostWaiting: 3)
        /// For a service that counts the questions and the seconds: a fifth of the questions, and the words come a few at a time.
        public static let sparing = Pace(pause: second * 8 / 10, again: nil, long: 6 * second, longer: 8 * second, longest: 10 * second, least: 4 * second, often: .max, mostWaiting: 1)
    }
    static let lookback = 6 * second, longPause = second * 6 / 10, shortPause = second * 3 / 10
    /// So much of what may be a soft voice is read as well. Loudness only guesses; the service knows.
    static let softly = second * 7 / 10
    /// A word dies away for so long after the last sound that was surely a voice, and so much of a soft one is worth a question
    /// once a pause has begun.
    static let fading = second * 15 / 100

    private struct Part {
        var sound = Data()
        /// Where something was last heard, and where it was surely a voice.
        var stirred = 0, loud = 0
        /// How much has stirred since the last sound that will be read.
        var stirring = 0
        /// Up to here there may be words; so far the sound was sent and read.
        var voiced = 0, sent = 0, read = 0
        /// What was sent once more, up to here, because the pause went on.
        var again = 0
        /// What was read last, and how much of the sound it covers.
        var text = "", covers = 0
        /// It ended in the middle of the talk, and is read once more up to there. Until then `text` runs on into the
        /// next part, which is left out.
        var cut = false
        var final: String?

        func isFinished(at pace: Pace) -> Bool {
            guard !text.isEmpty, read >= voiced, sound.count > pace.long else { return false }
            if sound.count > pace.longer { return sound.count - stirred >= Recording.shortPause }
            return sound.count - stirred >= Recording.longPause && (pace.again == nil || again > stirred && read >= again)
        }

        /// Nothing is being said, so the last word is over. All of it is to be read, also what was not loud enough to be surely a
        /// voice, and a question that was asked in the middle of it is not enough.
        mutating func rest() {
            guard voiced > 0, stirred - max(loud, voiced) <= 2 * Recording.fading || stirring >= Recording.fading else { return }
            voiced = max(voiced, min(sound.count, stirred + Recording.fading))
            stirring = 0
        }

        mutating func hear(_ more: Data, _ loudness: Loudness) {
            sound += more
            switch loudness {
            case .voice: (stirred, loud, voiced, stirring) = (sound.count, sound.count, sound.count, 0)
            case .stir:
                stirred = sound.count
                stirring += more.count
                if stirring >= Recording.softly { (voiced, stirring) = (sound.count, 0) }
            case .silence: break
            }
            // Of the silence before the first word a second is enough.
            if voiced == 0, sound.count > (stirring == 0 ? 2 : 5) * Recording.second {
                let less = sound.count - Recording.second
                sound = Data(sound.suffix(Recording.second))
                stirred = max(0, stirred - less)
            }
        }
    }
    public struct Request: Sendable {
        let part: Int, end: Int, final: Bool
        /// Bare samples.
        public let sound: Data
        /// It was not loud enough to be surely a voice.
        public let guess: Bool
    }

    private var parts = [Part()]
    private var waiting = 0
    private var over = false
    private let pace: Pace

    public init(_ pace: Pace = .quick) { self.pace = pace }

    public var text: String {
        var texts: [String] = []
        for (index, part) in parts.enumerated() {
            if part.cut, part.final == nil || parts[index + 1].read == 0 && parts[index + 1].voiced > 0 { texts.append(part.text); break }
            texts.append(part.final ?? part.text)
        }
        return texts.filter { !$0.isEmpty }.joined(separator: " ")
    }
    /// All that was said is in the text.
    public var settled: Bool { parts.allSatisfy { $0.read >= $0.voiced } }

    public mutating func hear(_ sound: Data, _ loudness: Loudness) {
        if parts[parts.count - 1].isFinished(at: pace) {
            parts[parts.count - 1].sound = Data()
            parts.append(Part())
        } else if parts[parts.count - 1].sound.count >= pace.longest { cut() }
        parts[parts.count - 1].hear(sound, loudness)
        let silent = parts[parts.count - 1].sound.count - parts[parts.count - 1].stirred
        if silent >= pace.pause { parts[parts.count - 1].rest() }
    }

    private mutating func cut() {
        let last = parts.count - 1, sound = parts[last].sound, end = Self.quietest(in: sound)
        var next = Part()
        next.sound = Data(sound.dropFirst(end))
        next.stirred = max(0, parts[last].stirred - end)
        next.loud = max(0, parts[last].loud - end)
        next.voiced = max(0, parts[last].voiced - end)
        parts[last].sound = Data(sound.prefix(end))
        (parts[last].cut, parts[last].voiced, parts[last].sent, parts[last].read) = (true, end, 0, 0)
        parts.append(next)
    }
    /// The middle of the quietest tenth of a second near the end.
    private static func quietest(in sound: Data) -> Int {
        let step = second / 10, start = (sound.count - lookback) / step * step
        func energy(_ at: Int) -> Double {
            sound.withUnsafeBytes { bytes in
                (at / 2..<(at + step) / 2).reduce(0) { $0 + pow(Double(bytes.loadUnaligned(fromByteOffset: $1 * 2, as: Int16.self)), 2) }
            }
        }
        // The last second may be a word that is not over.
        let best = stride(from: start, to: sound.count - second, by: step).min { energy($0) < energy($1) } ?? start
        return best + step / 2
    }

    /// The microphone is off.
    public mutating func finish() {
        over = true
        parts[parts.count - 1].rest()
    }

    /// The sound to read next, if it is time.
    public mutating func next() -> Request? {
        for (index, part) in parts.enumerated() {
            let silent = part.sound.count - part.stirred
            // Whatever it brings, nobody waits for it.
            if let again = pace.again, !over, index == parts.count - 1, part.voiced > 0, part.again <= part.stirred, silent >= again {
                (parts[index].again, parts[index].sent) = (part.sound.count, part.sound.count)
                waiting += 1
                return Request(part: index, end: part.sound.count, final: false, sound: part.sound, guess: true)
            }
            guard part.voiced > part.sent else { continue }
            let ending = over || index < parts.count - 1 || silent >= pace.pause
            let new = part.sound.count - part.sent
            let free = new >= pace.least && (waiting == 0 || waiting < pace.mostWaiting && new >= pace.often)
            guard ending || free && part.sound.count >= Self.second / 2 else { continue }
            parts[index].sent = part.sound.count
            waiting += 1
            return Request(part: index, end: part.sound.count, final: part.cut, sound: part.sound, guess: part.voiced > part.loud + 3 * Self.fading)
        }
        return nil
    }

    /// nil: the service failed, and the sound has to be read again.
    public mutating func answer(_ request: Request, _ text: String?) {
        waiting -= 1
        let index = request.part
        // Asked before the part was cut, so it says more than is left of it.
        guard request.final == parts[index].cut else {
            if let text, !text.isEmpty, request.end > parts[index].covers { (parts[index].text, parts[index].covers) = (text, request.end) }
            return
        }
        guard let text else {
            if parts[index].sent == request.end { parts[index].sent = parts[index].read }
            return
        }
        // An answer that covers more of the sound has overtaken this one.
        guard request.end > parts[index].read else { return }
        parts[index].read = request.end
        if request.final { (parts[index].final, parts[index].sound) = (text, Data()) } else if !text.isEmpty { (parts[index].text, parts[index].covers) = (text, request.end) }
    }
}
