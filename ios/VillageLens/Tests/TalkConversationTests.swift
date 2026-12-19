import XCTest

@testable import VillageLens

final class TalkConversationTests: XCTestCase {
    func testConversationKeepsBothSpeakersAndTranslationsNewestFirstAcrossReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TalkConversationStore(directory: directory)
        XCTAssertTrue(try store.load(for: "a3").isEmpty)

        let older = TalkTurnDetail(
            date: Date(timeIntervalSince1970: 1), speaker: .mine, manual: true, usedVoiceProfile: false, target: .hindi,
            speakerIssue: .shortSample,
            detectedSource: .english, transcript: "What is on the menu?", translation: "मेनू में क्या है?",
            outcome: "Translated")
        let newer = TalkTurnDetail(
            date: Date(timeIntervalSince1970: 2), speaker: .other, manual: false, usedVoiceProfile: true,
            target: .english,
            detectedSource: .english, hasHindiText: true, transcript: "आज दाल और चावल हैं।",
            translation: "There is dal and rice today.", outcome: "Translated")
        try store.save(older, for: "a3")
        var draft = newer
        draft.translation = ""
        draft.outcome = "Translation not completed"
        try store.save(draft, for: "a3")
        XCTAssertEqual(try store.load(for: "a3").first?.transcript, newer.transcript)
        try store.save(newer, for: "a3")

        let reopened = TalkConversationStore(directory: directory)
        let rows = try reopened.load(for: "a3")
        XCTAssertEqual(rows.map(\.id), [newer.id, older.id])
        XCTAssertEqual(rows.map(\.speaker), [.other, .mine])
        XCTAssertEqual(rows.map(\.source), [.hindi, .english])
        XCTAssertEqual(rows.map(\.detectedSource), [.english, .english])
        XCTAssertEqual(rows.map(\.target), [.english, .hindi])
        XCTAssertEqual(rows.map(\.speakerIssue), [nil, .shortSample])
        XCTAssertEqual(rows.map(\.transcript), [newer.transcript, older.transcript])
        XCTAssertEqual(rows.map(\.translation), [newer.translation, older.translation])
        XCTAssertTrue(try reopened.load(for: "a6").isEmpty)
    }

    func testHindiCaptionReviewRecognizesTransliterationAndMixedText() {
        let route = TalkRoute()
        XCTAssertTrue(TalkRoute.containsHindiText("Aaj hamare paas daal aur chawal hain."))
        XCTAssertTrue(TalkRoute.containsHindiText("Yahan kya hai?"))
        XCTAssertTrue(TalkRoute.containsHindiText("It’s ready, आप अभी आ सकते हैं।"))
        XCTAssertFalse(TalkRoute.containsHindiText("We still have rice and tea."))
        XCTAssertFalse(TalkRoute.containsHindiText("Table २"))
        XCTAssertTrue(route.needsMixedEnglishTranslation("Aaj hamare paas daal aur chawal hain."))
        XCTAssertFalse(route.needsMixedEnglishTranslation("We still have rice and tea."))
        XCTAssertEqual(TalkRoute.words(in: "YES, that’s right."), TalkRoute.words(in: "Yes, that's right!"))
    }

    @MainActor
    func testClearConversationRemovesOnlyTheCurrentTestersSavedTurns() throws {
        let directory = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TalkConversationStore(directory: directory)
        let turn = TalkTurnDetail(
            speaker: .mine, manual: true, usedVoiceProfile: false, target: .hindi,
            transcript: "Hello.", translation: "नमस्ते।")
        try store.save(turn, for: "a3")
        try store.save(turn, for: "a6")

        let talk = TalkModel(tester: "a3", conversationStore: store)
        talk.loadConversation()
        talk.chooseManualSpeaker(.other)
        talk.route.speakToThem = .kannada
        XCTAssertTrue(talk.canClearConversation)
        talk.clearConversation()

        XCTAssertTrue(talk.turnDetails.isEmpty)
        XCTAssertFalse(talk.canClearConversation)
        XCTAssertEqual(talk.speakerOrder.choice, .other)
        XCTAssertEqual(talk.route.speakToThem, .kannada)
        XCTAssertNil(talk.historyFailure)

        let reopened = TalkModel(tester: "a3", conversationStore: store)
        reopened.loadConversation()
        XCTAssertTrue(reopened.turnDetails.isEmpty)
        XCTAssertEqual(try store.load(for: "a6").map(\.id), [turn.id])
        try store.clear(for: "a3")
    }
}
