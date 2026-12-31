import Foundation

/// The words of a dictation as they are shown while it goes on.
///
/// Every answer of the voice service is a new reading of all the sound, and no two are quite alike: "ещё" becomes "еще"
/// and back, commas come and go, every reading ends in a full stop, and the last word may be only half of one. So a word
/// comes when it is there to stay. From then on only other words take its place, and only if reading after reading has them.
public struct Steady {
    /// A word, and all that stands between it and the next one. Languages without spaces have words, too.
    private struct Word {
        let text: String, key: String
        var trail: String
        init(_ text: Substring, _ trail: Substring) {
            (self.text, self.trail) = (String(text), String(trail))
            key = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        }
    }
    /// A stretch of the shown words that a reading has other words for.
    private struct Doubt { let place: Range<Int>, instead: Range<Int>, keys: [String]; var times: Int }

    /// So many readings in a row have to agree on other words than the ones that are shown.
    private static let sure = 4
    /// So many of the last words are changed at once when the talk went on in another way.
    private static let fresh = 2
    /// Which word is which: how far from its place one is looked for, and what it costs to pass one over.
    private static let reach = 12, passing = 0.25
    private var shown: [Word] = [], last: [Word] = []
    private var lead = "", end = ""
    private var doubts: [Doubt] = []

    public init() {}

    /// What stands behind the last word is only a guess for as long as somebody is speaking, and is left out.
    public var text: String { join(shown.dropLast()) + (shown.last?.text ?? "") }
    /// The same, when nothing more is to come.
    public var whole: String { shown.isEmpty ? "" : text + end }
    private func join(_ words: some Sequence<Word>) -> String { words.reduce(into: lead) { $0 += $1.text + $1.trail } }

    /// `complete`: nothing was being said when the sound ended, so its last word is a whole one.
    public mutating func read(_ reading: String, complete: Bool) {
        let (start, words) = Self.words(in: reading), before = last
        last = words
        // Silence is no reason to take back what was heard.
        guard !words.isEmpty else { return }
        if shown.isEmpty { lead = start }

        // Where both have the same word, or one that sounds like it, nothing is new. In between there may be others.
        let pairs = Self.pairs(shown, words)
        var found: [Doubt] = [], (here, there) = (0, 0)
        func doubt(_ place: Range<Int>, _ instead: Range<Int>) { found.append(Doubt(place: place, instead: instead, keys: words[instead].map(\.key), times: 1)) }
        for (old, new) in pairs {
            if old > here || new > there { doubt(here..<old, there..<new) }
            if shown[old].key != words[new].key { doubt(old..<old + 1, new..<new + 1) }
            (here, there) = (old + 1, new + 1)
        }
        // Behind the last of them the talk goes on.
        var next = there
        if here < shown.count {
            // It has gone on in another way than it is shown: what was just said was misheard.
            if there < words.count, shown.count - here <= Self.fresh { shown.removeSubrange(here...) } else {
                doubt(here..<shown.count, there..<words.count)
                next = words.count
            }
        }
        for at in found.indices { if let old = doubts.first(where: { $0.place == found[at].place && $0.keys == found[at].keys }) { found[at].times += old.times } }
        let all = shown.count
        func accepted(_ one: Doubt) -> Bool {
            // The last word was perhaps shown before it was over, and in a pause there will be no more readings.
            if complete, one.place == all - 1..<all, one.instead.upperBound == words.count { return true }
            // Words that are missing are worse than words that move.
            return one.times >= (one.instead.count > one.place.count + (one.place.isEmpty ? 0 : 1) ? 2 : Self.sure)
        }
        // From the end, so that the places of the others stay the same.
        for one in found.reversed() where accepted(one) { shown.replaceSubrange(one.place, with: words[one.instead]) }
        // Behind words that have changed, places are no longer what they were.
        let moved = found.first { accepted($0) && $0.place.count != $0.instead.count }?.place.lowerBound ?? .max
        doubts = found.filter { !accepted($0) && $0.place.upperBound <= moved }

        // The last word of a reading may be cut off in the middle, and the very first reading is a guess. The next one tells.
        let good = complete || words.last!.key == before.last?.key ? words.count : before.isEmpty ? 0 : words.count - 1
        if next < good {
            // What stands before a word comes with it, and stays like that.
            if !shown.isEmpty, next > 0 { shown[shown.count - 1].trail = words[next - 1].trail }
            shown += words[next..<good]
        }
        end = words.last!.trail.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Which word is which, in their order: as many as there are. Words that are spelled almost alike are the same one.
    private static func pairs(_ old: [Word], _ new: [Word]) -> [(Int, Int)] {
        let same = zip(old, new).prefix { $0.key == $1.key }.count
        let (left, right) = (old.count - same, new.count - same)
        var pairs = (0..<same).map { ($0, $0) }
        guard left > 0, right > 0 else { return pairs }
        // Of a long dictation both have about as many words, so a word is looked for only near its place.
        func near(_ i: Int, _ j: Int) -> Bool { abs(i - j) <= reach }
        var likeness = [[Double]](repeating: [Double](repeating: 0, count: right), count: left)
        var most = [[Double]](repeating: [Double](repeating: 0, count: right + 1), count: left + 1)
        // New words at the end are no surprise.
        for i in stride(from: left - 1, through: 0, by: -1) {
            most[i][right] = most[i + 1][right] - passing
            for j in stride(from: right - 1, through: 0, by: -1) {
                if near(i, j) { likeness[i][j] = alike(old[same + i].key, new[same + j].key) }
                let both = likeness[i][j] > 0 ? most[i + 1][j + 1] + likeness[i][j] : -.infinity
                most[i][j] = max(both, most[i + 1][j] - passing, most[i][j + 1] - passing)
            }
        }
        var (i, j) = (0, 0)
        while i < left, j < right {
            if likeness[i][j] > 0, most[i][j] == most[i + 1][j + 1] + likeness[i][j] { pairs.append((same + i, same + j)); (i, j) = (i + 1, j + 1) } else if most[i + 1][j] > most[i][j + 1] { i += 1 } else { j += 1 }
        }
        return pairs
    }
    /// 1: the same letters, 0: another word.
    private static func alike(_ one: String, _ other: String) -> Double {
        if one == other { return 1 }
        let (a, b) = (Array(one.unicodeScalars), Array(other.unicodeScalars)), longer = max(a.count, b.count)
        guard min(a.count, b.count) * 2 >= longer, longer > 2 else { return 0 }
        var row = Array(0...b.count)
        for i in a.indices {
            var corner = row[0]
            row[0] = i + 1
            for j in b.indices { (corner, row[j + 1]) = (row[j + 1], min(row[j] + 1, row[j + 1] + 1, corner + (a[i] == b[j] ? 0 : 1))) }
        }
        let share = 1 - Double(row[b.count]) / Double(longer)
        return share >= 0.5 ? share * 0.9 : 0
    }

    private static func words(in text: String) -> (lead: String, words: [Word]) {
        let places = text.wordPlaces
        guard let first = places.first else { return ("", []) }
        let words = places.enumerated().map { at, place in
            Word(text[place], text[place.upperBound..<(at + 1 < places.count ? places[at + 1].lowerBound : text.endIndex)])
        }
        return (String(text[..<first.lowerBound]), words)
    }
}

extension String {
    /// Where its words are, without what stands between them.
    public var wordPlaces: [Range<Index>] {
        var places: [Range<Index>] = []
        enumerateSubstrings(in: startIndex..., options: [.byWords, .substringNotRequired]) { _, place, _, _ in places.append(place) }
        return places
    }
}
