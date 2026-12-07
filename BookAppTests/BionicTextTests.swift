import Testing
import Foundation
@testable import BookApp

/// "Bold word starts" must only ever restyle text — never change it —
/// and should anchor each word on roughly its first 40% of letters.
struct BionicTextTests {

    private func boldParts(_ text: String) -> [String] {
        BionicText.boldRanges(in: text).map { String(text[$0]) }
    }

    @Test
    func boldLetterCountIsAboutFortyPercent() {
        #expect(BionicText.boldLetterCount(forWordOf: 0) == 0)
        #expect(BionicText.boldLetterCount(forWordOf: 1) == 1)
        #expect(BionicText.boldLetterCount(forWordOf: 2) == 1)
        #expect(BionicText.boldLetterCount(forWordOf: 3) == 1)
        #expect(BionicText.boldLetterCount(forWordOf: 4) == 2)
        #expect(BionicText.boldLetterCount(forWordOf: 5) == 2)
        #expect(BionicText.boldLetterCount(forWordOf: 6) == 3)
        #expect(BionicText.boldLetterCount(forWordOf: 8) == 4)
        #expect(BionicText.boldLetterCount(forWordOf: 13) == 6)
    }

    @Test
    func splitsEachWordAtItsStart() {
        #expect(boldParts("Newport's economic argument starts with an observation")
                == ["Newp", "econ", "argu", "sta", "wi", "a", "obser"])
    }

    @Test
    func skipsLeadingPunctuationAndNumbers() {
        #expect(boldParts("“Hello,” she said (twice) in 2024 — really.")
                == ["He", "s", "sa", "tw", "i", "rea"])
    }

    @Test
    func hyphenatedWordsGetAnAnchorPerPart() {
        #expect(boldParts("well-known four-step loop") == ["we", "kn", "fo", "st", "lo"])
    }

    @Test
    func emptyAndWhitespaceOnlyTextHasNoRanges() {
        #expect(boldParts("").isEmpty)
        #expect(boldParts("  \n\t ").isEmpty)
    }

    @Test
    func handlesAccentsAndEmojiWithoutSplittingCharacters() {
        #expect(boldParts("café naïveté 👍🏽 ok") == ["ca", "naï", "o"])
    }

    @Test
    func attributedStringKeepsTheExactCharacters() {
        let samples = [
            "Remarkable results rarely come from remarkable ambition.",
            "“Quotes” — dashes, well-known 1% gains… and café 👍🏽!",
            "",
            "   leading and trailing   ",
        ]
        for text in samples {
            let attr = BionicText.attributed(text, font: .body, boldFont: .body.bold())
            #expect(String(attr.characters) == text)
        }
    }

    @Test
    func rangesAreOrderedAndNonOverlapping() {
        let text = "You do not need more willpower. You need a better system."
        let ranges = BionicText.boldRanges(in: text)
        for (a, b) in zip(ranges, ranges.dropFirst()) {
            #expect(a.upperBound <= b.lowerBound)
        }
        #expect(ranges.count == 11)
    }
}
