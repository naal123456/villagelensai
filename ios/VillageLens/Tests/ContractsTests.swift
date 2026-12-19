import XCTest

@testable import VillageLens

final class ContractsTests: XCTestCase {
    func testTitleAndTesterSettingsShowTheInstalledVersionAndBuild() throws {
        let version = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let build = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        let installed = try XCTUnwrap(VillageLensBuild.installed)
        XCTAssertEqual(installed.badge, "\(version) (\(build))")
        XCTAssertEqual(installed.label(.english), "Version \(version) (build \(build))")
        XCTAssertEqual(installed.label(.kannada), "ಆವೃತ್ತಿ \(version) (ಬಿಲ್ಡ್ \(build))")
    }

    func testInvitationAcceptsOnlyConfiguredHTTPSOrigin() throws {
        let origin = try XCTUnwrap(URL(string: "https://villagelensai.com"))
        let token = "a3." + String(repeating: "a", count: 43)
        XCTAssertEqual(
            Enrollment.invitation(from: "https://villagelensai.com/access#enroll=\(token)", origin: origin), token)
        XCTAssertNil(Enrollment.invitation(from: "https://example.com/access#enroll=\(token)", origin: origin))
        XCTAssertNil(Enrollment.invitation(from: "https://villagelensai.com/access?enroll=\(token)", origin: origin))
        XCTAssertNil(Enrollment.invitation(from: "https://villagelensai.com/access#enroll=a3.short", origin: origin))
    }

    func testReadingShowsLocalEvidenceAndOnlyValidatedReviewCountsAsConsensus() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let result = try decoder.decode(
            StageReading.self, from: Data(#"{"result":{"brief_spoken_kn":"A page"}}"#.utf8))
        let disputed = try decoder.decode(Reading.self, from: Data(#"{"consensus_validated":false}"#.utf8))
        let stages = [3: result.result, 4: disputed]
        XCTAssertEqual(result.result.explanation, "A page")
        XCTAssertEqual(ReaderStageState.status(1, initial: true, stages: stages, failures: [1]), .local)
        XCTAssertEqual(ReaderStageState.status(3, initial: true, stages: stages, failures: []), .available)
        XCTAssertEqual(ReaderStageState.status(4, initial: true, stages: stages, failures: []), .inconclusive)
        let validated = try decoder.decode(Reading.self, from: Data(#"{"consensus_validated":true}"#.utf8))
        XCTAssertEqual(ReaderStageState.status(4, initial: true, stages: [4: validated], failures: []), .consensus)
    }

    func testUnzoomedReadingKeepsOverlayTapGestures() {
        XCTAssertEqual(ReadingImage.panMask(zoom: 1), .subviews)
        XCTAssertEqual(ReadingImage.panMask(zoom: 2), .all)
    }

    func testAnalysisClockStopsAtFirstCompletion() {
        let start = Date(timeIntervalSince1970: 100)
        var clock = ReadingClock(startedAt: start)
        XCTAssertEqual(clock.seconds(at: start.addingTimeInterval(7.9)), 7)
        clock.finish(at: start.addingTimeInterval(11))
        clock.finish(at: start.addingTimeInterval(25))
        XCTAssertEqual(clock.seconds(at: start.addingTimeInterval(25)), 11)
    }

    func testTalkPacketsKeepBrowserSizeAndSpeechGatePreservesPreroll() {
        var assembler = PCMFrameAssembler()
        XCTAssertTrue(assembler.append(Data(repeating: 0, count: 900)).isEmpty)
        let quiet = assembler.append(Data(repeating: 0, count: 2_300))
        XCTAssertEqual(quiet.map(\.samples), [1600])
        XCTAssertEqual(quiet.first?.level, 0)
        let loud = assembler.append(Data(repeating: 20, count: 6_400))
        XCTAssertEqual(loud.map(\.samples), [1600, 1600])
        var gate = TalkSpeechGate()
        XCTAssertNil(gate.detect(quiet[0]))
        XCTAssertNil(gate.detect(loud[0]))
        XCTAssertEqual(gate.detect(loud[1])?.count, 3)
    }

    func testTalkAutoReplyFollowsOnlyCompletedOtherSpeakerTurns() {
        var route = TalkRoute(speakToThem: .automatic)
        XCTAssertEqual(route.output(for: .mine), .hindi)
        route.heard(from: .other, source: "es", transcript: "Buenos días")
        XCTAssertEqual(route.output(for: .mine), .spanish)
        route.heard(from: .mine, source: "kn", transcript: "ನಮಸ್ಕಾರ")
        route.heard(from: .other, source: "hi", transcript: " ")
        route.heard(from: .other, source: "auto", transcript: "Hello")
        XCTAssertEqual(route.output(for: .mine), .spanish)
        route.heard(from: .other, source: "en", transcript: "Hello")
        XCTAssertEqual(route.output(for: .mine), .english)
        XCTAssertEqual(route.output(for: .other), .english)
        route.resetDetectedLanguage()
        XCTAssertEqual(route.output(for: .mine), .hindi)
    }

    func testTalkOutputChoicesAreIndependentAndCanMatch() {
        var route = TalkRoute(translateForMe: .kannada, speakToThem: .kannada)
        route.heard(from: .other, source: "es", transcript: "Buenos días")
        XCTAssertEqual(route.output(for: .mine), .kannada)
        XCTAssertEqual(route.output(for: .other), .kannada)
        route.speakToThem = .automatic
        XCTAssertEqual(route.output(for: .mine), .spanish)
        XCTAssertEqual(route.output(for: .other), .kannada)
    }

    func testTalkRoutesOtherPersonIndependentlyOfTheirSpokenLanguage() {
        let route = TalkRoute()
        XCTAssertEqual(route.output(for: .other), .english)
        XCTAssertEqual(route.output(for: .mine), .hindi)
        XCTAssertTrue(route.isAlreadyInTarget(.other, source: "en"))
        XCTAssertFalse(route.isAlreadyInTarget(.mine, source: "en"))
        XCTAssertFalse(route.isAlreadyInTarget(.mine, source: "kn"))
        XCTAssertFalse(route.isAlreadyInTarget(.other, source: "hi"))
        XCTAssertFalse(route.needsMixedEnglishTranslation("Yes, I can come in five minutes."))
        XCTAssertTrue(route.needsMixedEnglishTranslation("Yes, I’m coming, बस पाँच मिनट लगेंगे."))
        XCTAssertTrue(route.needsMixedEnglishTranslation("Yes, paanch minute lagenge."))
    }

    func testHindiTranslationCanPlayWithTheIPhoneVoiceWhenServerAudioIsMissing() throws {
        let reply = "मेनू में क्या है?"
        let result = TalkResponse(
            spokenText: "What is on the menu?", source: "en", translatedText: reply, target: "hi",
            problem: "SPEECH_UNAVAILABLE")
        XCTAssertEqual(
            result.playback(for: .hindi, speaker: .mine),
            TalkPlayback(text: reply, language: .hindi, speaker: .mine))
        XCTAssertNil(result.playback(for: .english, speaker: .mine))
        let sameLanguage = TalkResponse(spokenText: "What is on the menu?", source: "en")
        XCTAssertNil(sameLanguage.playback(for: .english, speaker: .other))
    }

    func testTalkUsesNativeSpeakerChoiceToSetServerTargetAndAllowKannadaInput() throws {
        let api = VillageAPI()
        let access = Enrollment(tester: "a3", cookie: "test", expiry: .distantFuture)
        let route = TalkRoute()
        let mine = try api.talkSocket(access, translateTo: route.output(for: .mine))
        let other = try api.talkSocket(access, translateTo: route.output(for: .other))
        defer {
            mine.cancel()
            other.cancel()
        }
        let mineURL = try XCTUnwrap(mine.originalRequest?.url)
        let otherURL = try XCTUnwrap(other.originalRequest?.url)
        let mineQuery = URLComponents(url: mineURL, resolvingAgainstBaseURL: false)?.queryItems
        let otherQuery = URLComponents(url: otherURL, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertTrue(mineQuery?.contains(URLQueryItem(name: "my_language", value: "hi")) == true)
        XCTAssertTrue(mineQuery?.contains(URLQueryItem(name: "other_language", value: "auto")) == true)
        XCTAssertTrue(mineQuery?.contains(URLQueryItem(name: "translate_to", value: "hi")) == true)
        XCTAssertTrue(otherQuery?.contains(URLQueryItem(name: "my_language", value: "en")) == true)
        XCTAssertTrue(otherQuery?.contains(URLQueryItem(name: "translate_to", value: "en")) == true)
    }

    func testFastAutoNegotiatesTargetAfterSpeechRecognition() throws {
        let api = VillageAPI()
        let access = Enrollment(tester: "a3", cookie: "test", expiry: .distantFuture)
        let socket = try api.talkSocket(access, translateTo: .english, deferTarget: true)
        defer { socket.cancel() }
        let url = try XCTUnwrap(socket.originalRequest?.url)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertTrue(query?.contains(URLQueryItem(name: "defer_target", value: "1")) == true)
        XCTAssertFalse(query?.contains(where: { $0.name == "translate_to" }) == true)
    }

    func testFastAutoUsesDistinctHindiButAsksForSharedOrMixedSpeech() {
        let route = TalkRoute()
        XCTAssertEqual(route.speakerCue(source: "hi", transcript: "मेन्यू में क्या है?"), .other)
        XCTAssertNil(route.speakerCue(source: "en", transcript: "What is on the menu?"))
        XCTAssertNil(route.speakerCue(source: "hi", transcript: "आज का special क्या है?"))
        XCTAssertNil(route.speakerCue(source: "kn", transcript: "ಇಲ್ಲಿ ಮೆನು ಏನು?"))
        XCTAssertNil(route.speakerCue(source: nil, transcript: "What is on the menu?"))
    }

    @MainActor
    func testFastAutoStartsWithoutAProfileAndAcceptsAOneTurnHint() {
        let speech = PCMFrame(bytes: Data(repeating: 1, count: 3_200), level: 0.2)
        let talk = TalkModel(tester: "a3", supportsDeferredTarget: true)
        XCTAssertEqual(talk.mode, .auto)
        talk.accept(speech)
        talk.accept(speech)
        XCTAssertNil(talk.speakerIssue)
        XCTAssertFalse(talk.checkingSpeaker)
        talk.hintSpeaker(.mine)
        XCTAssertEqual(talk.queuedSpeaker, .mine)
        XCTAssertEqual(talk.mode, .auto)
        XCTAssertNil(talk.nextSpeakerHint)
        talk.stop()
    }

    @MainActor
    func testFastAutoOnLegacyServerPromptsForAHintWithoutVoiceCheck() {
        let speech = PCMFrame(bytes: Data(repeating: 1, count: 3_200), level: 0.2)
        let talk = TalkModel(tester: "a3")
        talk.setMode(.auto)
        talk.accept(speech)
        talk.accept(speech)
        XCTAssertEqual(talk.speakerIssue, .hintNeeded)
        XCTAssertFalse(talk.checkingSpeaker)
        talk.hintSpeaker(.other)
        XCTAssertEqual(talk.queuedSpeaker, .other)
        XCTAssertEqual(talk.mode, .auto)
        talk.stop()
    }

    func testAutoKeepsTheLastKnownSpeakerWhenNoNewVoiceIsIdentified() {
        var order = TalkSpeakerOrder(choice: .automatic)
        XCTAssertEqual(order.next, .mine)
        order.remember(.mine)
        XCTAssertEqual(order.next, .mine)
        order.remember(.other)
        XCTAssertEqual(order.next, .other)
        order.choice = .mine
        XCTAssertEqual(order.next, .mine)
        order.choice = .other
        XCTAssertEqual(order.next, .other)
        order.choice = .automatic
        XCTAssertEqual(order.next, .other)
    }

    @MainActor
    func testAutoSpeakerTogglesFromMeAndRestoresTheLastManualSpeaker() {
        let talk = TalkModel(tester: "a3")
        XCTAssertEqual(talk.speakerOrder.choice, .mine)
        talk.setMode(.voiceCheck)
        XCTAssertEqual(talk.speakerOrder.choice, .automatic)
        talk.setMode(.manual)
        XCTAssertEqual(talk.speakerOrder.choice, .mine)

        talk.chooseManualSpeaker(.other)
        talk.setMode(.voiceCheck)
        XCTAssertEqual(talk.speakerOrder.choice, .automatic)
        XCTAssertEqual(talk.speakerOrder.next, .other)
        talk.setMode(.manual)
        XCTAssertEqual(talk.speakerOrder.choice, .other)

        talk.setMode(.voiceCheck)
        talk.chooseManualSpeaker(.mine)
        XCTAssertTrue(talk.isAutomatic)
        talk.setMode(.manual)
        XCTAssertEqual(talk.speakerOrder.choice, .other)
    }

    @MainActor
    func testConfirmingAnUncertainTurnDoesNotSwitchAutoToManual() {
        let speech = PCMFrame(bytes: Data(repeating: 1, count: 3_200), level: 0.2)
        let talk = TalkModel(tester: "a3")
        talk.setMode(.voiceCheck)

        for speaker in TalkSpeaker.allCases {
            talk.accept(speech)
            talk.accept(speech)
            talk.finishSpeaking()
            XCTAssertEqual(talk.speakerIssue, .noProfile)
            talk.hintSpeaker(speaker)
            XCTAssertEqual(talk.queuedSpeaker, speaker)
            XCTAssertEqual(talk.speakerOrder.choice, .automatic)
            XCTAssertNil(talk.speakerIssue)
            XCTAssertNil(talk.nextSpeakerHint)
            talk.stop()
        }

        talk.setMode(.manual)
        XCTAssertEqual(talk.speakerOrder.choice, .mine)
    }

    @MainActor
    func testHintBeforeSpeechIsConsumedByOneAutoTurn() {
        let speech = PCMFrame(bytes: Data(repeating: 1, count: 3_200), level: 0.2)
        let talk = TalkModel(tester: "a3")
        talk.setMode(.voiceCheck)
        talk.hintSpeaker(.other)
        XCTAssertEqual(talk.nextSpeakerHint, .other)
        talk.accept(speech)
        talk.accept(speech)
        XCTAssertEqual(talk.queuedSpeaker, .other)
        XCTAssertNil(talk.nextSpeakerHint)
        XCTAssertNil(talk.speakerIssue)
        XCTAssertTrue(talk.isAutomatic)

        talk.stop()
        talk.accept(speech)
        talk.accept(speech)
        XCTAssertNil(talk.queuedSpeaker)
        XCTAssertEqual(talk.speakerIssue, .noProfile)
        talk.stop()
    }

    func testManualOtherSpeakerWaitsUntilOutgoingTranslationFinishesPlaying() {
        var order = TalkSpeakerOrder(choice: .other)
        XCTAssertTrue(order.waitsForOutgoingAudio(queued: .mine, translating: nil, ready: nil, playing: nil))
        XCTAssertTrue(order.waitsForOutgoingAudio(queued: nil, translating: .mine, ready: nil, playing: nil))
        XCTAssertTrue(order.waitsForOutgoingAudio(queued: nil, translating: nil, ready: .mine, playing: nil))
        XCTAssertTrue(order.waitsForOutgoingAudio(queued: nil, translating: nil, ready: nil, playing: .mine))
        XCTAssertFalse(order.waitsForOutgoingAudio(queued: nil, translating: nil, ready: nil, playing: nil))
        XCTAssertFalse(order.waitsForOutgoingAudio(queued: nil, translating: nil, ready: nil, playing: .other))
        XCTAssertEqual(order.next, .other)

        order.choice = .automatic
        XCTAssertFalse(order.waitsForOutgoingAudio(queued: nil, translating: nil, ready: nil, playing: .mine))
    }

    func testResetStartsAutoWithMeAndKeepsManualSelection() {
        var order = TalkSpeakerOrder(choice: .automatic)
        order.remember(.other)
        XCTAssertEqual(order.next, .other)
        order.remember(.mine)
        XCTAssertEqual(order.next, .mine)
        order.choice = .other
        order.remember(.mine)
        XCTAssertEqual(order.next, .other)
    }

    func testResyncRestartsOnlyTheIdleTimer() {
        var budget = TalkSessionBudget()
        XCTAssertNil(budget.pauseReason(at: .zero, busy: false, turns: 4))
        budget.resetIdle()
        XCTAssertNil(budget.pauseReason(at: .seconds(44), busy: false, turns: 4))
        XCTAssertNil(budget.pauseReason(at: .seconds(45), busy: false, turns: 4))
        XCTAssertEqual(budget.pauseReason(at: .seconds(89), busy: false, turns: 4), .idle)
        budget.resetIdle()
        XCTAssertEqual(budget.pauseReason(at: .seconds(180), busy: false, turns: 4), .timeLimit)
        XCTAssertEqual(budget.pauseReason(at: .seconds(44), busy: false, turns: 12), .turnLimit)
    }

    func testTalkBudgetDoesNotTreatTranslationOrPlaybackAsSilence() {
        var budget = TalkSessionBudget()
        XCTAssertNil(budget.pauseReason(at: .seconds(1), busy: false, turns: 0))
        XCTAssertNil(budget.pauseReason(at: .seconds(46), busy: true, turns: 6))
        XCTAssertNil(budget.pauseReason(at: .seconds(70), busy: true, turns: 6))
        XCTAssertNil(budget.pauseReason(at: .seconds(71), busy: false, turns: 6))
        XCTAssertNil(budget.pauseReason(at: .seconds(115), busy: false, turns: 6))
        XCTAssertEqual(budget.pauseReason(at: .seconds(116), busy: false, turns: 6), .idle)
        XCTAssertEqual(budget.pauseReason(at: .seconds(180), busy: true, turns: 9), .timeLimit)
    }

    @MainActor
    func testQueuedReplyKeepsItsOpeningAndSurvivesPauseAndSoftSpeech() async {
        let first = PCMFrame(bytes: Data(repeating: 1, count: 3_200), level: 0.06)
        let second = PCMFrame(bytes: Data(repeating: 2, count: 3_200), level: 0.009)
        let silence = PCMFrame(bytes: Data(repeating: 0, count: 3_200), level: 0)
        let turn = CapturedTalkTurn(speaker: .other, beginning: [first], gate: TalkSpeechGate())
        // The turn can be recorded while no consumer is connected.
        for _ in 0..<18 { turn.append(silence) }
        XCTAssertFalse(turn.complete)
        turn.append(second)
        for _ in 0..<22 { turn.append(silence) }
        XCTAssertTrue(turn.complete)
        var buffered: [Data] = []
        for await frame in turn.frames { buffered.append(frame.bytes) }
        XCTAssertEqual(buffered.count, 42)
        XCTAssertEqual(buffered.first, first.bytes)
        XCTAssertEqual(buffered[19], second.bytes)
        XCTAssertEqual(turn.speaker, .other)
    }

    func testReadingBoundsAndKannadaSpeech() {
        let box = ImageBox(x: 90, y: 10, width: 30, height: 12)
        let rect = box.scaled(from: ImageDimensions(width: 100, height: 100), into: CGSize(width: 200, height: 200))
        XCTAssertEqual(rect, CGRect(x: 180, y: 20, width: 20, height: 24))
        XCTAssertEqual(Voices.language(for: "ಕನ್ನಡ", suggested: nil, fallback: .english), "kn-IN")
        let word = String(repeating: "a", count: 701)
        XCTAssertEqual(Voices.chunks(word).map(\.count), [350, 350, 1])
    }

    func testFrenchReadingOverridesSpanishHintsAndCanUseSentenceContext() {
        let french = "Bienvenue en France. Ce musée est ouvert tous les jours sauf le lundi."
        XCTAssertEqual(
            Voices.forPhoto(
                "Bienvenue", context: french, choice: .french, region: "es-ES",
                capture: "es-ES", fallback: .english), "fr-FR")
        XCTAssertEqual(
            Voices.forPhoto(
                "Bienvenue", context: french, choice: .automatic, region: "es-ES",
                capture: "es-ES", fallback: .english), "fr-FR")
        XCTAssertEqual(
            Voices.forPhoto(
                "Bienvenue", context: "", choice: .automatic, region: nil,
                capture: "fr-FR", fallback: .english), "fr-FR")
        XCTAssertEqual(
            Voices.forPhoto(
                "ಕನ್ನಡ", context: french, choice: .french, region: "es-ES",
                capture: "es-ES", fallback: .english), "kn-IN")
        let spanish = "Las entradas para el museo se pueden comprar en la recepción principal."
        XCTAssertEqual(
            Voices.forPhoto(
                "entradas", context: spanish, choice: .automatic, region: nil,
                capture: nil, fallback: .english), "es-ES")
    }

    func testNativeReaderDefaultsToEnglishAndRemembersChoicesByTester() throws {
        let suite = "org.villagelens.reader.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("kn", forKey: "reader-language")
        XCTAssertEqual(ReaderLanguage.preferred(for: nil, defaults: defaults), .english)
        XCTAssertEqual(ReaderLanguage.preferred(for: "a3", defaults: defaults), .english)
        ReaderLanguage.kannada.save(for: "a3", defaults: defaults)
        let reloaded = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(ReaderLanguage.preferred(for: "a3", defaults: reloaded), .kannada)
        XCTAssertEqual(ReaderLanguage.preferred(for: "a1", defaults: reloaded), .english)
    }

    func testExplainUsesDetailThenSummaryAndOnlyPromotesValidatedReview() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let summary = try decoder.decode(Reading.self, from: Data(#"{"summary_kn":"Short summary"}"#.utf8))
        let detail = try decoder.decode(Reading.self, from: Data(#"{"detailed_spoken_kn":"Full detail"}"#.utf8))
        let disputed = try decoder.decode(
            Reading.self,
            from: Data(#"{"detailed_spoken_kn":"Conflicting review","consensus_validated":false}"#.utf8))
        let validated = try decoder.decode(
            Reading.self,
            from: Data(#"{"detailed_spoken_kn":"Validated review","consensus_validated":true}"#.utf8))
        XCTAssertEqual(
            Reading.bestExplanation(stages: [2: summary, 3: detail, 4: disputed], initial: nil)?.explanation,
            "Full detail")
        XCTAssertEqual(Reading.bestExplanation(stages: [2: summary], initial: nil)?.explanation, "Short summary")
        XCTAssertEqual(
            Reading.bestExplanation(stages: [3: detail, 4: validated], initial: nil)?.explanation,
            "Validated review")
        XCTAssertNil(Reading.bestExplanation(stages: [4: disputed], initial: nil))
    }

    func testExplainUsesReturnedSectionsInOrderEvenWithAnEarlierBriefSummary() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let summary = try decoder.decode(
            Reading.self,
            from: Data(#"{"brief_spoken_kn":"A stack of books."}"#.utf8))
        let detail = try decoder.decode(
            Reading.self,
            from: Data(
                """
                {"brief_spoken_kn":"A stack of books.","spoken_sections":[
                  {"text_kn":"A stack of books."},
                  {"text_kn":"The top cover shows a green leaf.","box":{"x":2,"y":5,"width":50,"height":30}},
                  {"text_kn":"The lower spine has a white label.","box":{"x":7,"y":41,"width":47,"height":12}}]}
                """.utf8))
        let selected = try XCTUnwrap(Reading.bestExplanation(stages: [2: summary, 3: detail], initial: nil))
        XCTAssertEqual(
            selected.passages.map(\.text),
            [
                "A stack of books.", "The top cover shows a green leaf.", "The lower spine has a white label.",
            ])
        XCTAssertNil(selected.passages[0].box)
        XCTAssertEqual(selected.passages[1].box?.y, 5)
        XCTAssertEqual(selected.passages[2].box?.y, 41)
    }

    func testObjectModeKeepsPrimaryTextAndPrefersSmallerOverlappingRegions() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let reading = try decoder.decode(
            Reading.self,
            from: Data(
                """
                {"primary_text":{"detected":true,"box":{"x":4,"y":5,"width":64,"height":64}},
                 "objects":[
                    {"name_kn":"Page","purpose_kn":"The whole page","box":{"x":0,"y":0,"width":100,"height":100}},
                    {"name_kn":"Label","purpose_kn":"Identifies the book","box":{"x":10,"y":15,"width":16,"height":10}}]}
                """.utf8))
        let size = ImageDimensions(width: 100, height: 100)
        let objects = reading.objectRegions(in: size, language: .english)
        XCTAssertEqual(objects.count, 2)
        XCTAssertTrue(objects[0].text.hasPrefix("Main text"))
        XCTAssertTrue(objects[1].text.hasPrefix("Label"))
        let boxes = objects.compactMap { $0.box?.scaled(from: size, into: CGSize(width: 100, height: 100)) }
        XCTAssertEqual(ReadingImage.hit(at: CGPoint(x: 15, y: 19), boxes: boxes), 1)
        XCTAssertEqual(ReadingImage.hit(at: CGPoint(x: 45, y: 26), boxes: boxes), 0)
        XCTAssertNil(ReadingImage.hit(at: CGPoint(x: 95, y: 95), boxes: boxes))
    }

    func testAPIRejectsExternalURLAndBuildsSameOriginSocket() throws {
        let origin = try XCTUnwrap(URL(string: "https://villagelensai.com"))
        let api = VillageAPI(origin: origin)
        XCTAssertThrowsError(try api.endpoint("//example.com/api/capture"))
        XCTAssertThrowsError(try api.endpoint("/api/capture?next=example.com"))
        XCTAssertEqual(
            try api.endpoint("/api/talk/turn", socket: true).absoluteString,
            "wss://villagelensai.com/api/talk/turn")
    }
}

private final class FixtureURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    private static let secret = String(repeating: "b", count: 64)

    override func startLoading() {
        guard let url = request.url else { return }
        let status: Int
        let body: String
        var headers = ["Content-Type": "application/json"]
        switch url.path {
        case "/access/link":
            XCTAssertEqual(request.httpMethod, "POST")
            status = 200
            body = #"{"destination":"/a/?tester=a3"}"#
            let time = Int(Date().timeIntervalSince1970)
            headers["Set-Cookie"] = "villagelens_access_v2=\(time).\(Self.secret); Secure; HttpOnly; Path=/"
        case "/api/gallery":
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-VillageLens-Tester-ID"), "a3")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-VillageLens-Output-Language"), "en")
            XCTAssertTrue(request.value(forHTTPHeaderField: "Cookie")?.hasSuffix(".\(Self.secret)") == true)
            status = 200
            body = #"{"items":[],"review_mode":true}"#
        default:
            status = 401
            body = #"{"error":"ACCESS_REQUIRED"}"#
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

extension ContractsTests {
    func testEnrollmentAndGalleryUseExistingNativeHTTPContract() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureURLProtocol.self]
        let api = VillageAPI(configuration: configuration)
        let token = "a3." + String(repeating: "c", count: 43)
        let access = try await api.enroll(invitation: "https://villagelensai.com/access#enroll=\(token)")
        XCTAssertEqual(access.tester, "a3")
        let gallery = try await api.gallery(access, language: .english)
        XCTAssertTrue(gallery.reviewMode)
        do {
            _ = try await api.talkConfig(access)
            XCTFail("An expired session must surface an enrollment error.")
        } catch VillageError.expired {
            // No credential remains usable after the server rejects its session.
        }
    }

    func testObjectsDecodeWithServerNamesAndPurposes() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let object = try decoder.decode(
            SceneRegion.self, from: Data(#"{"name_kn":"A sign","purpose_kn":"Shows directions"}"#.utf8))
        XCTAssertEqual(object.title, "A sign")
        XCTAssertEqual(object.reading, "A sign. Shows directions")
    }
}
