import SwiftUI

/// "Bold word starts" (bionic reading): the opening letters of every word
/// are set bold so the eye has an anchor to jump between. A reading aid
/// some people prefer — the characters themselves are never changed, so
/// anything that addresses the paragraph by index (narration highlights,
/// the speed cursor, search) is unaffected.
enum BionicText {
    /// How many leading letters of a word with `letters` letters are bold:
    /// one for short words, otherwise about 40%, rounded up.
    static func boldLetterCount(forWordOf letters: Int) -> Int {
        guard letters > 0 else { return 0 }
        if letters <= 3 { return 1 }
        return (letters * 2 + 4) / 5   // ceil(0.4 × letters), in integers
    }

    /// The ranges of `text` to embolden — one per word, in order. Words are
    /// split at whitespace and at hyphens/dashes/slashes, leading
    /// punctuation is skipped ("“Hello" bolds from the H), and words with
    /// no letters (numbers, bare punctuation) are left alone.
    static func boldRanges(in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var i = text.startIndex
        let end = text.endIndex
        while i < end {
            // Skip separators.
            while i < end, isSeparator(text[i]) { i = text.index(after: i) }
            guard i < end else { break }
            let wordStart = i
            while i < end, !isSeparator(text[i]) { i = text.index(after: i) }
            let word = text[wordStart..<i]

            let letterCount = word.reduce(0) { $0 + ($1.isLetter ? 1 : 0) }
            let target = boldLetterCount(forWordOf: letterCount)
            guard target > 0, let first = word.firstIndex(where: \.isLetter) else { continue }

            var seen = 0
            var j = first
            while j < word.endIndex {
                if text[j].isLetter { seen += 1 }
                j = text.index(after: j)
                if seen == target { break }
            }
            ranges.append(first..<j)
        }
        return ranges
    }

    /// `text` as an attributed string in `font`, with the word starts in
    /// `boldFont`. The character content is identical to `text`.
    static func attributed(_ text: String, font: Font, boldFont: Font) -> AttributedString {
        var out = AttributedString()
        var cursor = text.startIndex
        func append(_ slice: Substring, _ f: Font) {
            guard !slice.isEmpty else { return }
            var piece = AttributedString(String(slice))
            piece.font = f
            out.append(piece)
        }
        for range in boldRanges(in: text) {
            append(text[cursor..<range.lowerBound], font)
            append(text[range], boldFont)
            cursor = range.upperBound
        }
        append(text[cursor...], font)
        return out
    }

    private static func isSeparator(_ c: Character) -> Bool {
        c.isWhitespace || c == "-" || c == "–" || c == "—" || c == "/"
    }
}

/// Memo for the reader's bold-word-start paragraphs. A plain reference
/// type held in `@State`: writing to it during a render never invalidates
/// the view. Everything is dropped when the look (font, size, theme…)
/// changes.
final class BionicParagraphCache {
    private var signature = ""
    private var entries: [Int: (text: String, value: AttributedString)] = [:]

    func value(for index: Int, signature: String, text: String) -> AttributedString? {
        guard signature == self.signature, let entry = entries[index], entry.text == text else { return nil }
        return entry.value
    }

    func store(_ value: AttributedString, for index: Int, signature: String, text: String) {
        if signature != self.signature {
            self.signature = signature
            entries.removeAll(keepingCapacity: true)
        }
        entries[index] = (text, value)
    }
}
