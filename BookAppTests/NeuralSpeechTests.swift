import Testing
import Foundation
@testable import BookApp

/// Pure text + parameter plumbing for the on-device neural voice.
@Suite("NeuralSpeech")
struct NeuralSpeechTests {

    @Test func splitsIntoSentencesWithExactRanges() {
        let text = "Depth is scarce, so it is valuable. People who concentrate learn faster than those who don't."
        let sentences = NeuralSpeech.sentences(in: text)
        #expect(sentences.count == 2)
        for sentence in sentences {
            #expect((text as NSString).substring(with: sentence.range) == sentence.text)
        }
        #expect(sentences[0].text == "Depth is scarce, so it is valuable.")
    }

    @Test func mergesShortFragmentsIntoNeighbours() {
        let text = "No. It is also far more valuable than people assume. Why?"
        let sentences = NeuralSpeech.sentences(in: text)
        #expect(sentences.count == 1)
        #expect(sentences[0].text == text)
    }

    @Test func neverDropsWords() {
        let text = "One.  Two!\nThree? Dr. Smith paid $3.50 for it, e.g. yesterday. “Quoted sentence.” Tail"
        let spoken = NeuralSpeech.sentences(in: text).map(\.text).joined(separator: " ")
        #expect(spoken.split(whereSeparator: \.isWhitespace) == text.split(whereSeparator: \.isWhitespace))
    }

    @Test func rangesAreUTF16AndNonOverlapping() {
        // Emoji + curly quotes: UTF-16 length differs from Character count.
        let text = "The café’s rule was simple 😀 and everyone followed it. Then came a second, much longer sentence to follow."
        let sentences = NeuralSpeech.sentences(in: text)
        var cursor = 0
        for sentence in sentences {
            #expect(sentence.range.location >= cursor)
            #expect(NSMaxRange(sentence.range) <= (text as NSString).length)
            #expect((text as NSString).substring(with: sentence.range) == sentence.text)
            cursor = NSMaxRange(sentence.range)
        }
    }

    @Test func shortAndEmptyInput() {
        #expect(NeuralSpeech.sentences(in: "Hi.").map(\.text) == ["Hi."])
        #expect(NeuralSpeech.sentences(in: "").isEmpty)
        #expect(NeuralSpeech.sentences(in: " \n ").isEmpty)
    }

    @Test func rateMapsToSpeedMultiplier() {
        #expect(NeuralSpeech.speed(forRate: 0.5) == 1.0)    // AVSpeech default = normal speed
        #expect(NeuralSpeech.speed(forRate: 0.6) == 1.2)
        #expect(NeuralSpeech.speed(forRate: 0.0) == 0.5)    // clamped low
        #expect(NeuralSpeech.speed(forRate: 1.0) == 2.0)    // clamped high
    }

    @Test func voiceLabels() {
        #expect(NeuralSpeech.voiceLabel("af_heart") == "Heart · US · Female")
        #expect(NeuralSpeech.voiceLabel("bm_george") == "George · UK · Male")
        #expect(NeuralSpeech.voiceLabel("custom") == "custom")
    }

    @Test func pickerShowsEnglishVoicesFeaturedFirst() {
        let voices = NeuralSpeech.pickerVoices(from: ["zf_xiaobei", "am_adam", "bf_emma", "af_heart", "jf_alpha"])
        #expect(voices == ["af_heart", "bf_emma", "am_adam"])
    }
}
