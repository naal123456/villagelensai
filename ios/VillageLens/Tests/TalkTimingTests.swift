import XCTest

@testable import VillageLens

final class TalkTimingTests: XCTestCase {
    func testTurnTimingUsesBrowserPauseOnlyInQuickMode() {
        var quick = TalkUtteranceEnd(preroll: 2, pace: .quick)
        var natural = TalkUtteranceEnd(preroll: 2)
        for _ in 0..<6 {
            XCTAssertFalse(quick.append(loud: false))
            XCTAssertFalse(natural.append(loud: false))
        }
        XCTAssertTrue(quick.append(loud: false))
        for _ in 6..<21 {
            XCTAssertFalse(natural.append(loud: false))
        }
        XCTAssertTrue(natural.append(loud: false))
    }

    @MainActor
    func testTurnTimingPreferenceIsSavedPerTester() throws {
        let name = "talk-pace-\(UUID().uuidString)"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { preferences.removePersistentDomain(forName: name) }
        let talk = TalkModel(tester: "a3", preferences: preferences)
        XCTAssertEqual(talk.pace, .natural)
        talk.pace = .quick
        XCTAssertEqual(TalkModel(tester: "a3", preferences: preferences).pace, .quick)
        XCTAssertEqual(TalkModel(tester: "a6", preferences: preferences).pace, .natural)
    }

    func testMilestonesAreMeasuredFromTheLastSpokenFrame() throws {
        let end = ContinuousClock.now
        var clock = TalkTurnClock(speechEndedAt: end)
        XCTAssertNil(clock.timing)
        clock.captureFinishedAt = end.advanced(by: .milliseconds(2200))
        clock.sentAt = end.advanced(by: .milliseconds(2400))
        clock.transcriptReadyAt = end.advanced(by: .seconds(3))
        clock.translationReadyAt = end.advanced(by: .milliseconds(4200))
        clock.audioReadyAt = end.advanced(by: .milliseconds(4700))
        let timing = try XCTUnwrap(clock.timing)
        XCTAssertEqual(try XCTUnwrap(timing.captureFinished), 2.2, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(timing.sent), 2.4, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(timing.transcriptReady), 3, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(timing.translationReady), 4.2, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(timing.audioReady), 4.7, accuracy: 0.001)
        XCTAssertNil(timing.playbackStarted)
    }

    func testLatencySummaryUsesMedianAndRequiresEnoughSamplesForP95() throws {
        XCTAssertNil(TalkLatencySummary(samples: []))
        let small = try XCTUnwrap(TalkLatencySummary(samples: [8, 2]))
        XCTAssertEqual(small.median, 5)
        XCTAssertNil(small.p95)
        let summary = try XCTUnwrap(TalkLatencySummary(samples: [8, 2, 4, 1, 3]))
        XCTAssertEqual(summary.count, 5)
        XCTAssertEqual(summary.median, 3)
        XCTAssertEqual(summary.p95, 8)
    }
}
