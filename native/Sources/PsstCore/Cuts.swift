import Foundation

/// Words of a dictation that were an answer to the island and are no part of the message. Its text is read again and again
/// with all that was said, so they are taken out of every reading.
public struct Cuts {
    private var all: [(words: String, at: Int)] = []
    /// Read once more, a word may stand a little earlier.
    private static let loose = 24
    private static let marks = CharacterSet.punctuationCharacters

    public init() {}

    /// `text`: a reading that has the words, without all that was taken out before.
    public mutating func cut(_ words: String, from text: String) {
        guard !words.isEmpty, let place = text.range(of: words, options: .backwards) else { return }
        all.append((words, text.distance(from: text.startIndex, to: place.lowerBound)))
    }
    public func left(of text: String) -> String {
        all.reduce(text) { left, one in
            let from = left.index(left.startIndex, offsetBy: max(0, one.at - Self.loose), limitedBy: left.endIndex) ?? left.endIndex
            guard let place = left.range(of: one.words, options: [.caseInsensitive, .diacriticInsensitive], range: from..<left.endIndex) else { return left }
            return Self.remove(place, from: left)
        }
    }
    public static func without(_ words: String, in text: String) -> String {
        text.range(of: words, options: .backwards).map { remove($0, from: text) } ?? text
    }

    /// With the mark behind it and the space before it, so that what stands around it still fits together.
    private static func remove(_ place: Range<String.Index>, from text: String) -> String {
        var (start, end) = (place.lowerBound, place.upperBound)
        while end < text.endIndex, text[end].unicodeScalars.allSatisfy(marks.contains) { end = text.index(after: end) }
        while start > text.startIndex, text[text.index(before: start)].isWhitespace { start = text.index(before: start) }
        if start == text.startIndex { while end < text.endIndex, text[end].isWhitespace { end = text.index(after: end) } }
        return String(text[..<start] + text[end...])
    }
}
