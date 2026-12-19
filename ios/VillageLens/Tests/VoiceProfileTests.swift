import XCTest

@testable import VillageLens

final class VoiceProfileTests: XCTestCase {
    func testProfileSeparatesConfidentMatchesFromInconclusiveSpeech() throws {
        let profile = try XCTUnwrap(VoiceProfile(samples: [vector(1, 0), vector(0.8, 0.6)]))
        XCTAssertEqual(profile.speaker(for: vector(0.95, 0.2)), .mine)
        XCTAssertEqual(profile.speaker(for: vector(-0.2, 0.1, 1)), .other)
        XCTAssertNil(profile.speaker(for: vector(0.5, 0, 0.87)))
        XCTAssertNil(profile.speaker(for: vector(0, 0)))
        XCTAssertNil(VoiceProfile(samples: [vector(1, 0), vector(.nan, 0)]))
    }

    func testEnrollmentSamplesMustMatchEachOther() throws {
        let consistent = try XCTUnwrap(VoiceProfile(samples: [vector(1, 0), vector(0.8, 0.6)]))
        XCTAssertTrue(consistent.samplesAgree)
        let inconsistent = try XCTUnwrap(VoiceProfile(samples: [vector(1, 0), vector(0, 1)]))
        XCTAssertFalse(inconsistent.samplesAgree)
    }

    func testSavedProfileCanBeReplacedAndRemovedPerTester() throws {
        let tester = "voice-profile-test-" + UUID().uuidString
        defer { try? VoiceProfileStore.remove(for: tester) }
        let original = try XCTUnwrap(VoiceProfile(samples: [vector(1, 0), vector(0.8, 0.6)]))
        let replacement = try XCTUnwrap(VoiceProfile(samples: [vector(0, 1), vector(0, 1, 0.1)]))
        XCTAssertNil(VoiceProfileStore.load(for: tester))
        try VoiceProfileStore.save(original, for: tester)
        XCTAssertEqual(VoiceProfileStore.load(for: tester)?.speaker(for: vector(1, 0)), .mine)
        XCTAssertNil(VoiceProfileStore.load(for: tester + "-other"))
        try VoiceProfileStore.save(replacement, for: tester)
        XCTAssertEqual(VoiceProfileStore.load(for: tester)?.speaker(for: vector(1, 0)), .other)
        try VoiceProfileStore.remove(for: tester)
        XCTAssertNil(VoiceProfileStore.load(for: tester))
    }

    @MainActor
    func testCheckingSpeakerPreservesOpeningAudioAndCapsTheSample() async throws {
        let loud = PCMFrame(bytes: Data(repeating: 17, count: 3_200), level: 0.2)
        let quiet = PCMFrame(bytes: Data(repeating: 0, count: 3_200), level: 0)
        let turn = CapturedTalkTurn(
            speaker: .mine, beginning: [quiet, loud, loud], gate: TalkSpeechGate(), useVoiceProfile: true)
        XCTAssertNil(turn.takeVoiceSample())
        for _ in 0..<22 { turn.append(loud) }
        let sample = try XCTUnwrap(turn.takeVoiceSample())
        XCTAssertTrue(sample.usableForTurn)
        XCTAssertEqual(sample.voicedPackets, 24)
        XCTAssertEqual(sample.activity.count, 25)
        turn.append(quiet)
        turn.finish()
        XCTAssertNil(turn.takeVoiceSample())
        var frames = turn.frames.makeAsyncIterator()
        let opening = await frames.next()
        XCTAssertEqual(opening?.bytes, quiet.bytes)
        var remaining = 0
        while await frames.next() != nil { remaining += 1 }
        XCTAssertEqual(remaining, 25)
    }

    @MainActor
    func testShortOrManuallyRoutedTurnNeedsNoVoiceInference() throws {
        let loud = PCMFrame(bytes: Data(repeating: 1, count: 3_200), level: 0.2)
        let short = CapturedTalkTurn(
            speaker: .mine, beginning: [loud, loud], gate: TalkSpeechGate(), useVoiceProfile: true)
        short.finish()
        XCTAssertFalse(try XCTUnwrap(short.takeVoiceSample()).usableForTurn)
        let manual = CapturedTalkTurn(speaker: .other, beginning: [loud], gate: TalkSpeechGate(), manual: true)
        manual.finish()
        XCTAssertNil(manual.takeVoiceSample())
        XCTAssertEqual(manual.speaker, .other)
    }

    @MainActor
    func testUnassignedAutoTurnPreservesAudioForExplicitSpeakerAfterAPause() async {
        let opening = PCMFrame(bytes: Data(repeating: 17, count: 3_200), level: 0.2)
        let turn = CapturedTalkTurn(speaker: .mine, beginning: [opening], gate: TalkSpeechGate())
        turn.finish()
        XCTAssertNil(turn.assignedSpeaker)
        turn.assignSpeaker(.other)
        XCTAssertEqual(turn.assignedSpeaker, .other)
        XCTAssertTrue(turn.manual)
        var frames = turn.frames.makeAsyncIterator()
        let first = await frames.next()
        XCTAssertEqual(first?.bytes, opening.bytes)
    }

    @MainActor
    func testManualOverrideCanCorrectOpenTurnWithoutChangingACompletedTurn() {
        let loud = PCMFrame(bytes: Data(repeating: 17, count: 3_200), level: 0.2)
        let turn = CapturedTalkTurn(
            speaker: .mine, beginning: [loud, loud], gate: TalkSpeechGate(), useVoiceProfile: true)
        XCTAssertEqual(turn.selectSpeaker(.other, awaitingSubmission: true), .corrected)
        XCTAssertTrue(turn.manual)
        turn.finish()
        XCTAssertNil(turn.takeVoiceSample())
        XCTAssertEqual(turn.selectSpeaker(.mine, awaitingSubmission: true), .unchanged)
        XCTAssertEqual(turn.speaker, .other)
    }

    @MainActor
    func testSwitchingManualSpeakersFinishesThePreviousTurn() {
        let loud = PCMFrame(bytes: Data(repeating: 17, count: 3_200), level: 0.2)
        let turn = CapturedTalkTurn(speaker: .mine, beginning: [loud], gate: TalkSpeechGate(), manual: true)
        XCTAssertEqual(turn.selectSpeaker(.mine, awaitingSubmission: false), .unchanged)
        XCTAssertEqual(turn.selectSpeaker(.other, awaitingSubmission: false), .finish)
        XCTAssertEqual(turn.selectSpeaker(.other, awaitingSubmission: true), .finish)
        XCTAssertEqual(turn.selectSpeaker(.automatic, awaitingSubmission: true), .finish)
        XCTAssertEqual(turn.speaker, .mine)
    }

    func testBundledModelProducesAnEmbedding() async throws {
        var sample = VoiceSample()
        var packet = Data()
        for index in 0..<1_600 {
            let phase = Double(index) * 2 * Double.pi / 16_000
            let value = Int16(4_000 * sin(phase * 130) + 1_500 * sin(phase * 800))
            let bits = UInt16(bitPattern: value)
            packet.append(UInt8(truncatingIfNeeded: bits))
            packet.append(UInt8(bits >> 8))
        }
        for _ in 0..<24 { sample.append(PCMFrame(bytes: packet, level: 0.1), voiced: true) }
        let features = try await VoiceProfileEncoder.shared.encode(sample)
        XCTAssertEqual(features.count, VoiceProfile.dimensions)
        XCTAssertTrue(features.allSatisfy(\.isFinite))
        let profile = try XCTUnwrap(VoiceProfile(samples: [features, features]))
        XCTAssertEqual(profile.speaker(for: features), .mine)
    }

    private func vector(_ first: Float, _ second: Float, _ third: Float = 0) -> [Float] {
        [first, second, third] + Array(repeating: 0, count: VoiceProfile.dimensions - 3)
    }
}
