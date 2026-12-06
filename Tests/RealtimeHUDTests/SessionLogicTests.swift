import Testing
@testable import RealtimeHUD

struct EchoDetectionTests {
    @Test func repeatedSpeechIsAnEcho() {
        #expect(EchoDetection.isEcho("明日の会議は十時からです", of: "明日の会議は十時からです"))
    }

    @Test func mostlyOverlappingSpeechIsAnEcho() {
        #expect(EchoDetection.isEcho("明日の会議は十時から", of: "それでは明日の会議は十時からです"))
    }

    @Test func unrelatedSpeechIsNotAnEcho() {
        #expect(!EchoDetection.isEcho("了解です、確認します", of: "明日の会議は十時からです"))
    }

    @Test func nothingFromTheOtherSideIsNeverAnEcho() {
        #expect(!EchoDetection.isEcho("明日の会議は十時からです", of: ""))
    }

    @Test func singleCharacterCannotBeAnEcho() {
        #expect(!EchoDetection.isEcho("あ", of: "あ"))
    }

    @Test func whitespaceAndPunctuationAreIgnored() {
        #expect(EchoDetection.isEcho("明日、会議。", of: "明日 会議"))
    }

    @Test func thresholdIsSixtyPercentOfMyBigrams() {
        let others = "あいうえお"
        #expect(EchoDetection.isEcho("あいうえおか", of: others) == (4.0 / 5.0 >= 0.6))
        #expect(!EchoDetection.isEcho("あいかきくけ", of: others))
    }

    @Test func bigramsAreOverlappingCharacterPairs() {
        #expect(EchoDetection.bigrams("あいう") == ["あい", "いう"])
        #expect(EchoDetection.bigrams("あ").isEmpty)
        #expect(EchoDetection.bigrams("a b!").count == 1)
    }
}

struct FragmentJoiningTests {
    @Test func flushesOnJapaneseAndAsciiSentenceEnds() {
        for ending in ["。", "？", "！", "?", "!"] {
            #expect(FragmentJoining.shouldFlush("確認します" + ending))
        }
    }

    @Test func holdsAnIncompleteFragment() {
        #expect(!FragmentJoining.shouldFlush("確認しますが"))
        #expect(!FragmentJoining.shouldFlush(""))
    }

    @Test func flushesOnlyAfterTheLengthCapIsExceeded() {
        #expect(!FragmentJoining.shouldFlush(String(repeating: "あ", count: 120)))
        #expect(FragmentJoining.shouldFlush(String(repeating: "あ", count: 121)))
    }
}
