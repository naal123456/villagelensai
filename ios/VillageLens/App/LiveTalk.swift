import AVFoundation
import NaturalLanguage
import SwiftUI

struct TalkSpeechGate {
    private var noise = 0.0
    private var preceding: [PCMFrame] = []
    private var loudFrames = 0

    func isLoud(_ frame: PCMFrame) -> Bool { frame.level >= max(420.0 / 32_768.0, noise * 2.5) }

    func hasContinuingSpeech(_ frame: PCMFrame) -> Bool {
        frame.level >= max(240.0 / 32_768.0, noise * 1.6)
    }

    mutating func detect(_ frame: PCMFrame) -> [PCMFrame]? {
        let loud = isLoud(frame)
        if !loud { noise = noise * 0.9 + frame.level * 0.1 }
        preceding.append(frame)
        if preceding.count > 4 { preceding.removeFirst() }
        loudFrames = loud ? loudFrames + 1 : 0
        return loudFrames >= 2 ? preceding : nil
    }
}

enum TalkSpeaker: String, CaseIterable, Codable, Identifiable {
    case mine, other
    var id: String { rawValue }
    func title(_ language: ReaderLanguage) -> String {
        self == .mine ? language.label("Me", "ನಾನು") : language.label("Other person", "ಇನ್ನೊಬ್ಬರು")
    }
}

enum TalkSpeakerChoice: String {
    case mine, other, automatic
    var speaker: TalkSpeaker? { TalkSpeaker(rawValue: rawValue) }
}

enum TalkMode: String, CaseIterable, Identifiable {
    case manual, auto, voiceCheck

    var id: Self { self }

    func title(_ language: ReaderLanguage) -> String {
        switch self {
        case .manual: language.label("Manual", "ಹಸ್ತಚಾಲಿತ")
        case .auto: language.label("Auto", "ಸ್ವಯಂ")
        case .voiceCheck: language.label("Voice Check", "ಧ್ವನಿ ಪರಿಶೀಲನೆ")
        }
    }
}

struct TalkSpeakerOrder {
    var choice: TalkSpeakerChoice
    private var lastKnown: TalkSpeaker = .mine
    var next: TalkSpeaker { choice.speaker ?? lastKnown }

    init(choice: TalkSpeakerChoice = .mine) { self.choice = choice }

    mutating func remember(_ speaker: TalkSpeaker) { lastKnown = speaker }

    func waitsForOutgoingAudio(
        queued: TalkSpeaker?, translating: TalkSpeaker?, ready: TalkSpeaker?, playing: TalkSpeaker?
    ) -> Bool {
        choice != .automatic && (queued == .mine || translating == .mine || ready == .mine || playing == .mine)
    }
}

enum TalkPauseReason: Equatable {
    case idle, turnLimit, timeLimit

    func message(_ language: ReaderLanguage) -> String {
        switch self {
        case .idle:
            language.label("Paused after 45 seconds of silence.", "45 ಸೆಕೆಂಡುಗಳ ಮೌನದ ನಂತರ ವಿರಾಮ.")
        case .turnLimit:
            language.label("This session reached 12 turns.", "ಈ ಅವಧಿಯ 12 ಮಾತುಗಳು ಮುಗಿದಿವೆ.")
        case .timeLimit:
            language.label("This session reached three minutes.", "ಈ ಅವಧಿಯ ಮೂರು ನಿಮಿಷ ಮುಗಿದಿವೆ.")
        }
    }
}

struct TalkSessionBudget {
    private var idleSince: Duration?

    mutating func resetIdle() { idleSince = nil }

    mutating func pauseReason(at elapsed: Duration, busy: Bool, turns: Int) -> TalkPauseReason? {
        if turns >= 12 { return .turnLimit }
        if elapsed >= .seconds(180) { return .timeLimit }
        if busy {
            idleSince = nil
        } else if let idleSince {
            if elapsed - idleSince >= .seconds(45) { return .idle }
        } else {
            idleSince = elapsed
        }
        return nil
    }
}

struct TalkRoute {
    var translateForMe: TalkLanguage = .english
    var speakToThem: TalkLanguage = .hindi
    private(set) var lastHeardLanguage: TalkLanguage?

    func output(for speaker: TalkSpeaker) -> TalkLanguage {
        if speaker == .other { return translateForMe }
        return speakToThem == .automatic ? lastHeardLanguage ?? .hindi : speakToThem
    }

    func isAlreadyInTarget(_ speaker: TalkSpeaker, source: String?) -> Bool {
        source == output(for: speaker).rawValue
    }

    func speakerCue(source: String?, transcript: String) -> TalkSpeaker? {
        let otherLanguage = speakToThem == .automatic ? lastHeardLanguage : speakToThem
        guard let otherLanguage, source == otherLanguage.rawValue, otherLanguage != translateForMe,
            otherLanguage != .english, otherLanguage != .kannada
        else { return nil }
        if otherLanguage == .hindi {
            let hasHindi = transcript.unicodeScalars.contains {
                (0x0900...0x097f).contains($0.value) && $0.properties.isAlphabetic
            }
            let hasLatin = transcript.range(of: "[A-Za-z]", options: .regularExpression) != nil
            guard hasHindi, !hasLatin else { return nil }
        }
        return .other
    }

    mutating func heard(from speaker: TalkSpeaker, source: String?, transcript: String) {
        guard speaker == .other, let source, let detected = TalkLanguage(rawValue: source),
            detected != .automatic, !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }
        lastHeardLanguage = detected
    }

    mutating func resetDetectedLanguage() {
        lastHeardLanguage = nil
    }

    func needsMixedEnglishTranslation(_ text: String) -> Bool {
        guard translateForMe == .english else { return false }
        if Self.containsHindiText(text) { return true }
        guard output(for: .mine) == .hindi, Self.words(in: text).count > 1 else { return false }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return (recognizer.languageHypotheses(withMaximum: 3)[.english] ?? 0) < 0.85
    }

    static func containsHindiText(_ text: String) -> Bool {
        if text.unicodeScalars.contains(where: { (0x0900...0x097f).contains($0.value) && $0.properties.isAlphabetic }) {
            return true
        }
        let tokens = Set(words(in: text))
        let distinct = [
            "chahiye", "mujhe", "aapko", "humare", "hamare", "aapke", "kitne", "lagenge", "lagega", "paanch", "samajh",
            "nahin",
        ]
        if !tokens.isDisjoint(with: distinct) { return true }
        let common = [
            "abhi", "achha", "aap", "bataiye", "hain", "hai", "hum", "karo", "kya", "kaun", "kahan", "ke", "ki", "ko",
            "mein", "nahi", "padega", "raha", "rahi", "sakte", "theek", "yeh", "yahan",
        ]
        return tokens.intersection(common).count >= 2
    }

    static func words(in text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}

enum TalkPace: String, CaseIterable, Identifiable {
    case natural, quick

    var id: Self { self }
    var quietFrames: Int { self == .natural ? 22 : 7 }

    func title(_ language: ReaderLanguage) -> String {
        switch self {
        case .natural: language.label("Natural · 2.2 s", "ಸಹಜ · 2.2 ಸೆ")
        case .quick: language.label("Quick · 0.7 s", "ತ್ವರಿತ · 0.7 ಸೆ")
        }
    }
}

struct TalkUtteranceEnd {
    private let quietFrames: Int
    private var frames: Int
    private var quiet = 0

    init(preroll: Int, pace: TalkPace = .natural) {
        frames = preroll
        quietFrames = pace.quietFrames
    }

    mutating func append(loud: Bool) -> Bool {
        frames += 1
        quiet = loud ? 0 : quiet + 1
        return quiet >= quietFrames || frames >= 140
    }
}

enum TalkSpeakerChange: Equatable {
    case unchanged, corrected, finish
}

enum TalkSpeakerIssue: String, Codable {
    case noProfile, shortSample, inconclusive, unavailable, ambiguousLanguage, hintNeeded

    func reason(_ language: ReaderLanguage) -> String {
        switch self {
        case .noProfile:
            language.label("No voice profile.", "ಧ್ವನಿ ಪ್ರೊಫೈಲ್ ಇಲ್ಲ.")
        case .shortSample:
            language.label("Speech was too short to match.", "ಧ್ವನಿ ಹೊಂದಿಸಲು ಮಾತು ಚಿಕ್ಕದಾಗಿದೆ.")
        case .inconclusive:
            language.label("Voice match uncertain.", "ಧ್ವನಿ ಹೊಂದಿಕೆ ಖಚಿತವಾಗಿಲ್ಲ.")
        case .unavailable:
            language.label("Voice check unavailable.", "ಧ್ವನಿ ಪರಿಶೀಲನೆ ಲಭ್ಯವಿಲ್ಲ.")
        case .ambiguousLanguage:
            language.label("The language could fit either speaker.", "ಭಾಷೆ ಇಬ್ಬರಲ್ಲಿ ಯಾರದ್ದೂ ಆಗಿರಬಹುದು.")
        case .hintNeeded:
            language.label("Auto needs a speaker hint on this server.", "ಈ ಸರ್ವರ್‌ನಲ್ಲಿ ಸ್ವಯಂ ಆಯ್ಕೆಗೆ ಮಾತುಗಾರರ ಸುಳಿವು ಬೇಕು.")
        }
    }
}

@MainActor
final class CapturedTalkTurn {
    var speaker: TalkSpeaker
    var manual: Bool
    var usedVoiceProfile = false
    private(set) var usedSpeakerHint = false
    private(set) var usedLanguageCue = false
    let deferredTarget: Bool
    var speakerIssue: TalkSpeakerIssue?
    private var voiceSample: VoiceSample?
    let started = ContinuousClock.now
    let startedAt = Date()
    var clock = TalkTurnClock()
    let frames: AsyncStream<PCMFrame>
    private let pipe: AsyncStream<PCMFrame>.Continuation
    private let speakerHints: AsyncStream<TalkSpeaker>
    private let speakerHintPipe: AsyncStream<TalkSpeaker>.Continuation
    private let gate: TalkSpeechGate
    private var endpoint: TalkUtteranceEnd
    private(set) var complete = false
    var assignedSpeaker: TalkSpeaker? { manual || usedVoiceProfile || usedLanguageCue ? speaker : nil }

    init(
        speaker: TalkSpeaker, beginning: [PCMFrame], gate: TalkSpeechGate, manual: Bool = false,
        useVoiceProfile: Bool = false, pace: TalkPace = .natural, deferredTarget: Bool = false
    ) {
        self.speaker = speaker
        self.manual = manual
        self.gate = gate
        self.deferredTarget = deferredTarget
        voiceSample = useVoiceProfile ? VoiceSample() : nil
        (frames, pipe) = AsyncStream.makeStream(of: PCMFrame.self, bufferingPolicy: .bufferingOldest(140))
        (speakerHints, speakerHintPipe) = AsyncStream.makeStream(
            of: TalkSpeaker.self, bufferingPolicy: .bufferingNewest(1))
        endpoint = TalkUtteranceEnd(preroll: beginning.count, pace: pace)
        for frame in beginning {
            pipe.yield(frame)
            voiceSample?.append(frame, voiced: gate.hasContinuingSpeech(frame))
        }
    }

    func append(_ frame: PCMFrame) {
        pipe.yield(frame)
        let voiced = gate.hasContinuingSpeech(frame)
        if voiced { clock.speechEndedAt = .now }
        voiceSample?.append(frame, voiced: voiced)
        if endpoint.append(loud: voiced) { finish() }
    }

    func takeVoiceSample() -> VoiceSample? {
        guard let sample = voiceSample, complete || sample.readyForTurn else { return nil }
        voiceSample = nil
        return sample
    }

    func selectSpeaker(_ choice: TalkSpeakerChoice, awaitingSubmission: Bool) -> TalkSpeakerChange {
        guard !complete else { return .unchanged }
        if manual { return choice.speaker == speaker ? .unchanged : .finish }
        guard let speaker = choice.speaker else { return .unchanged }
        guard awaitingSubmission else { return self.speaker == speaker ? .unchanged : .finish }
        assignSpeaker(speaker)
        return .corrected
    }

    func assignSpeaker(_ speaker: TalkSpeaker, usingHint: Bool = false) {
        self.speaker = speaker
        manual = true
        usedSpeakerHint = usingHint
        usedLanguageCue = false
        usedVoiceProfile = false
        voiceSample = nil
        speakerHintPipe.yield(speaker)
        speakerHintPipe.finish()
    }

    func applyLanguageCue(_ speaker: TalkSpeaker) {
        self.speaker = speaker
        usedLanguageCue = true
    }

    func waitForSpeakerHint() async throws -> TalkSpeaker {
        let timeout = Task {
            try await Task.sleep(for: .seconds(15))
            speakerHintPipe.finish()
        }
        defer { timeout.cancel() }
        for await speaker in speakerHints { return speaker }
        try Task.checkCancellation()
        throw VillageError.talk("SPEAKER_NOT_CHOSEN")
    }

    func cancelSpeakerWait() { speakerHintPipe.finish() }

    func finish() {
        guard !complete else { return }
        complete = true
        clock.captureFinishedAt = .now
        pipe.finish()
    }

}

struct TalkPlayback: Equatable {
    let audio: Data?
    let text: String
    let language: TalkLanguage
    let speaker: TalkSpeaker
    var timing: TalkPlaybackTiming?

    init(audio: Data? = nil, text: String, language: TalkLanguage, speaker: TalkSpeaker) {
        self.audio = audio
        self.text = text
        self.language = language
        self.speaker = speaker
    }
}

struct TalkResponse {
    var spokenText = ""
    var source: String?
    var translatedText = ""
    var target: String?
    var audio: Data?
    var problem: String?

    func playback(for output: TalkLanguage, speaker: TalkSpeaker) -> TalkPlayback? {
        guard target == output.rawValue, audio != nil || !translatedText.isEmpty else { return nil }
        return TalkPlayback(audio: audio, text: translatedText, language: output, speaker: speaker)
    }
}

@MainActor
final class TalkModel: ObservableObject {
    @Published var route = TalkRoute()
    @Published var pace: TalkPace {
        didSet { preferences.set(pace.rawValue, forKey: paceKey) }
    }
    @Published private(set) var active = false
    @Published private(set) var microphoneReady = false
    @Published private(set) var recordingSpeaker: TalkSpeaker?
    @Published private(set) var queuedSpeaker: TalkSpeaker?
    @Published private(set) var queuedComplete = false
    @Published private(set) var checkingSpeaker = false
    @Published private(set) var speakerIssue: TalkSpeakerIssue?
    @Published private(set) var playbackBlocksCapture = false
    @Published private(set) var translating = false
    @Published private(set) var playing = false
    @Published private(set) var pauseReason: TalkPauseReason?
    @Published private(set) var speakerOrder = TalkSpeakerOrder()
    @Published private(set) var mode: TalkMode
    @Published private(set) var nextSpeakerHint: TalkSpeaker?
    @Published private(set) var unassignedText = ""
    @Published private(set) var turnDetails: [TalkTurnDetail] = []
    @Published private(set) var currentTurn: TalkTurnDetail?
    @Published private(set) var historyFailure: String?
    @Published private(set) var failure: String?
    @Published private var replay: TalkPlayback?
    var canReplay: Bool { replay != nil && !playing && recordingSpeaker == nil }
    var isAutomatic: Bool { speakerOrder.choice == .automatic }
    var isListeningWithoutSpeaker: Bool { capturing != nil && capturing?.assignedSpeaker == nil }
    var draining: Bool { pauseReason != nil }
    var canReset: Bool { active && microphoneReady && !draining }
    var canClearConversation: Bool { !turnDetails.isEmpty || currentTurn?.hasText == true || historyFailure != nil }
    var waitingForOutgoingAudio: Bool {
        capturing == nil
            && speakerOrder.waitsForOutgoingAudio(
                queued: queued?.assignedSpeaker, translating: serverTask == nil ? nil : currentTurn?.speaker,
                ready: pendingPlayback?.speaker, playing: playbackSpeaker)
    }

    private let mic = TalkMicrophone()
    private let audio = AudioOutput()
    private let tester: String
    private let conversationStore: TalkConversationStore
    private let preferences: UserDefaults
    private let paceKey: String
    private let supportsDeferredTarget: Bool
    private var didLoadConversation = false
    private var api: VillageAPI?
    private var access: Enrollment?
    private var captureTask: Task<Void, Never>?
    private var speakerTask: Task<Void, Never>?
    private var serverTask: Task<Void, Never>?
    private var playbackTask: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var generation = UUID()
    private var retryBusyAfterReset = false
    private var lastManualChoice: TalkSpeakerChoice = .mine
    private var gate = TalkSpeechGate()
    private var voiceProfile: VoiceProfile?
    private var capturing: CapturedTalkTurn?
    private var queued: CapturedTalkTurn?
    private var languageTurn: CapturedTalkTurn?
    private var pendingPlayback: TalkPlayback?
    private var playbackSpeaker: TalkSpeaker?
    private var turns = 0
    private var budget = TalkSessionBudget()
    private var startedAt = ContinuousClock.now

    init(
        tester: String, conversationStore: TalkConversationStore = TalkConversationStore(),
        preferences: UserDefaults = .standard, supportsDeferredTarget: Bool = false
    ) {
        self.tester = tester
        self.conversationStore = conversationStore
        self.preferences = preferences
        self.supportsDeferredTarget = supportsDeferredTarget
        mode = supportsDeferredTarget ? .auto : .manual
        speakerOrder = TalkSpeakerOrder(choice: supportsDeferredTarget ? .automatic : .mine)
        paceKey = "VillageLensTalkPace.\(tester)"
        pace = preferences.string(forKey: paceKey).flatMap(TalkPace.init(rawValue:)) ?? .natural
    }

    func loadConversation() {
        guard !didLoadConversation else { return }
        didLoadConversation = true
        do {
            turnDetails = try conversationStore.load(for: tester)
        } catch {
            historyFailure = "Couldn’t load saved conversation turns."
        }
    }

    func start(api: VillageAPI, access: Enrollment) {
        guard !active, playbackTask == nil else { return }
        self.api = api
        self.access = access
        voiceProfile = VoiceProfileStore.load(for: access.tester)
        if mode == .voiceCheck, voiceProfile != nil {
            Task { try? await VoiceProfileEncoder.shared.prepare() }
        }
        route.resetDetectedLanguage()
        speakerOrder.remember(lastManualChoice.speaker ?? .mine)
        turns = 0
        budget = TalkSessionBudget()
        pauseReason = nil
        failure = nil
        active = true
        captureTask = Task {
            do {
                guard await AVAudioApplication.requestRecordPermission() else { throw VillageError.microphone }
                try Task.checkCancellation()
                try mic.start()
                microphoneReady = true
                startedAt = .now
                timer = Task {
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(1))
                        guard !Task.isCancelled else { return }
                        checkBudget()
                    }
                }
                await listen(mic.frames())
            } catch {
                guard !Task.isCancelled else { return }
                stop()
                failure = (error as? VillageError)?.errorDescription ?? VillageError.microphone.localizedDescription
            }
        }
    }

    private func listen(_ frames: AsyncStream<PCMFrame>) async {
        for await frame in frames {
            guard !Task.isCancelled else { return }
            accept(frame)
        }
    }

    func reset() {
        guard canReset else { return }
        resetTurn(savingAs: "Interrupted by reset")
    }

    func clearConversation() {
        do {
            try conversationStore.clear(for: tester)
        } catch {
            historyFailure = "Couldn’t clear saved conversation turns on this iPhone."
            return
        }
        resetTurn(savingAs: nil)
        turnDetails.removeAll()
        historyFailure = nil
    }

    private func resetTurn(savingAs outcome: String?) {
        retryBusyAfterReset = retryBusyAfterReset || serverTask != nil
        discardActiveTurn(savingAs: outcome)
        replay = nil
        failure = nil
        speakerOrder.remember(.mine)
        nextSpeakerHint = nil
        budget.resetIdle()
        guard canReset else {
            stopIfDrained()
            return
        }
        captureTask?.cancel()
        let frames = mic.frames()
        captureTask = Task { await listen(frames) }
    }

    func setMode(_ mode: TalkMode) {
        guard mode != self.mode else { return }
        self.mode = mode
        nextSpeakerHint = nil
        chooseSpeaker(mode == .manual ? lastManualChoice : .automatic, confirmPending: false)
        if mode == .voiceCheck, voiceProfile != nil {
            Task { try? await VoiceProfileEncoder.shared.prepare() }
        }
    }

    func chooseManualSpeaker(_ speaker: TalkSpeaker) {
        guard !isAutomatic else { return }
        if let turn = languageTurn, turn.assignedSpeaker == nil {
            turn.assignSpeaker(speaker)
        }
        chooseSpeaker(speaker == .mine ? .mine : .other, confirmPending: true)
    }

    func hintSpeaker(_ speaker: TalkSpeaker) {
        guard isAutomatic else { return }
        if let turn = languageTurn, turn.assignedSpeaker == nil {
            turn.assignSpeaker(speaker, usingHint: true)
        } else if let turn = queued, turn.assignedSpeaker == nil {
            speakerTask?.cancel()
            turn.assignSpeaker(speaker, usingHint: true)
            speakerReady(turn)
        } else if !draining {
            nextSpeakerHint = speaker
        }
    }

    func clearSpeakerHint() { nextSpeakerHint = nil }

    private func chooseSpeaker(_ choice: TalkSpeakerChoice, confirmPending: Bool) {
        let unassigned = queued.flatMap { $0.assignedSpeaker == nil ? $0 : nil }
        let canConfirm = confirmPending && unassigned != nil && choice.speaker != nil
        guard speakerOrder.choice != choice || canConfirm else { return }
        if let speaker = choice.speaker ?? speakerOrder.choice.speaker { speakerOrder.remember(speaker) }
        speakerOrder.choice = choice
        if choice != .automatic { lastManualChoice = choice }
        if let speaker = choice.speaker, let turn = unassigned {
            if confirmPending {
                speakerTask?.cancel()
                turn.assignSpeaker(speaker)
                speakerReady(turn)
            }
            return
        }
        guard let turn = capturing else { return }
        switch turn.selectSpeaker(choice, awaitingSubmission: queued === turn) {
        case .unchanged:
            break
        case .corrected:
            speakerTask?.cancel()
            speakerReady(turn)
        case .finish:
            finishCapture()
        }
    }

    func finishSpeaking() {
        guard capturing != nil else { return }
        finishCapture()
    }

    private func checkBudget() {
        guard pauseReason == nil else { return }
        let busy =
            capturing != nil || checkingSpeaker || queued?.assignedSpeaker != nil
            || serverTask != nil || pendingPlayback != nil || playbackTask != nil
        pauseReason = budget.pauseReason(at: startedAt.duration(to: .now), busy: busy, turns: turns)
        stopIfDrained()
    }

    func accept(_ frame: PCMFrame) {
        if waitingForOutgoingAudio {
            gate = TalkSpeechGate()
            return
        }
        if playing {
            let blocks = !mic.echoCancelled
            if playbackBlocksCapture != blocks { playbackBlocksCapture = blocks }
            if blocks {
                gate = TalkSpeechGate()
                if capturing != nil { finishCapture() }
                return
            }
        }
        if let capturing {
            capturing.append(frame)
            if capturing.complete { finishCapture() } else { checkSpeaker(for: capturing) }
            return
        }
        guard !draining, queued == nil, languageTurn == nil || languageTurn?.assignedSpeaker != nil,
            let beginning = gate.detect(frame)
        else { return }
        let automatic = isAutomatic
        let useVoiceProfile = mode == .voiceCheck && nextSpeakerHint == nil && voiceProfile != nil
        let deferredTarget = mode == .auto && nextSpeakerHint == nil && supportsDeferredTarget
        let turn = CapturedTalkTurn(
            speaker: speakerOrder.next, beginning: beginning,
            gate: gate, manual: !automatic, useVoiceProfile: useVoiceProfile, pace: pace, deferredTarget: deferredTarget
        )
        if let hint = nextSpeakerHint {
            turn.assignSpeaker(hint, usingHint: true)
            nextSpeakerHint = nil
        }
        capturing = turn
        queued = turn
        recordingSpeaker = turn.speaker
        queuedSpeaker = turn.assignedSpeaker
        checkingSpeaker = useVoiceProfile
        if turn.assignedSpeaker == nil, !useVoiceProfile, !deferredTarget {
            speakerIssue = mode == .voiceCheck ? .noProfile : .hintNeeded
        } else {
            speakerIssue = nil
        }
        turn.speakerIssue = speakerIssue
        turns += 1
        checkBudget()
        submitNext()
    }

    private func finishCapture() {
        let finished = capturing
        finished?.finish()
        capturing = nil
        recordingSpeaker = nil
        queuedComplete = queued?.complete == true
        gate = TalkSpeechGate()
        if let finished, queued === finished, checkingSpeaker {
            checkSpeaker(for: finished)
        }
        playPending()
        stopIfDrained()
    }

    private func checkSpeaker(for turn: CapturedTalkTurn) {
        guard checkingSpeaker, queued === turn, let voiceProfile, let sample = turn.takeVoiceSample() else { return }
        guard sample.usableForTurn else {
            speakerNeedsConfirmation(.shortSample)
            return
        }
        speakerTask = Task {
            let features = try? await VoiceProfileEncoder.shared.encode(sample)
            guard !Task.isCancelled, queued === turn else { return }
            guard let features else {
                speakerNeedsConfirmation(.unavailable)
                return
            }
            guard let speaker = voiceProfile.speaker(for: features) else {
                speakerNeedsConfirmation(.inconclusive)
                return
            }
            turn.speaker = speaker
            turn.usedVoiceProfile = true
            speakerReady(turn)
        }
    }

    private func speakerNeedsConfirmation(_ issue: TalkSpeakerIssue) {
        speakerTask = nil
        checkingSpeaker = false
        speakerIssue = issue
        queued?.speakerIssue = issue
        stopIfDrained()
    }

    private func speakerReady(_ turn: CapturedTalkTurn) {
        speakerTask = nil
        checkingSpeaker = false
        speakerIssue = nil
        queuedSpeaker = turn.speaker
        if turn.usedVoiceProfile { speakerOrder.remember(turn.speaker) }
        if capturing === turn {
            recordingSpeaker = turn.speaker
        }
        submitNext()
        stopIfDrained()
    }

    private func submitNext() {
        guard serverTask == nil, pendingPlayback == nil, let turn = queued,
            turn.deferredTarget || turn.assignedSpeaker != nil, let api, let access
        else { return }
        let route = self.route
        queued = nil
        queuedSpeaker = nil
        queuedComplete = false
        let expected = generation
        let retryBusy = retryBusyAfterReset
        retryBusyAfterReset = false
        languageTurn = turn.deferredTarget ? turn : nil
        if let speaker = turn.assignedSpeaker, !turn.deferredTarget {
            currentTurn = makeTurnDetail(turn, speaker: speaker, target: route.output(for: speaker))
        }
        serverTask = Task {
            guard generation == expected, !Task.isCancelled else { return }
            translating = true
            failure = nil
            replay = nil
            do {
                let result = try await requestTurn(turn, route: route, api: api, access: access, retryBusy: retryBusy)
                try Task.checkCancellation()
                guard let speaker = turn.assignedSpeaker else { throw VillageError.invalidResponse }
                self.route.heard(
                    from: speaker, source: currentTurn?.source?.rawValue ?? result.source, transcript: result.spokenText
                )
                try await display(result, turn: turn, route: route, api: api, access: access)
                record(turn, outcome: turnOutcome(result, speaker: speaker, route: route))
            } catch {
                guard generation == expected, !Task.isCancelled else { return }
                if capturing === turn { finishCapture() }
                let code: String
                if case VillageError.talk(let value) = error { code = value } else { code = "Unavailable" }
                record(turn, outcome: code)
                failure = (error as? VillageError)?.errorDescription ?? VillageError.talk("").localizedDescription
            }
            guard generation == expected, !Task.isCancelled else { return }
            if languageTurn === turn {
                languageTurn = nil
                unassignedText = ""
                if speakerIssue == .ambiguousLanguage { speakerIssue = nil }
            }
            translating = false
            serverTask = nil
            playPending()
            submitNext()
            stopIfDrained()
        }
    }

    private func makeTurnDetail(_ turn: CapturedTalkTurn, speaker: TalkSpeaker, target: TalkLanguage) -> TalkTurnDetail
    {
        TalkTurnDetail(
            date: turn.startedAt, speaker: speaker, manual: turn.manual, usedVoiceProfile: turn.usedVoiceProfile,
            target: target, speakerIssue: turn.speakerIssue,
            usedSpeakerHint: turn.usedSpeakerHint ? true : nil, usedLanguageCue: turn.usedLanguageCue ? true : nil)
    }

    private func requestTurn(
        _ turn: CapturedTalkTurn, route: TalkRoute, api: VillageAPI, access: Enrollment, retryBusy: Bool
    ) async throws -> TalkResponse {
        let delays: [Duration] = retryBusy ? [.seconds(1), .seconds(2), .seconds(3)] : []
        for delay in delays {
            do {
                return try await openTurn(turn, route: route, api: api, access: access)
            } catch VillageError.talk("TALK_BUSY") {
                try await Task.sleep(for: delay)
            }
        }
        return try await openTurn(turn, route: route, api: api, access: access)
    }

    private func openTurn(
        _ turn: CapturedTalkTurn, route: TalkRoute, api: VillageAPI, access: Enrollment
    ) async throws -> TalkResponse {
        try Task.checkCancellation()
        let output = turn.deferredTarget ? route.translateForMe : route.output(for: turn.speaker)
        let socket = try api.talkSocket(access, translateTo: output, deferTarget: turn.deferredTarget)
        self.socket = socket
        defer {
            socket.cancel(with: .goingAway, reason: nil)
            if self.socket === socket { self.socket = nil }
        }
        socket.resume()
        return try await run(turn, socket: socket, decoder: api.decoder, route: route)
    }

    private func run(
        _ turn: CapturedTalkTurn, socket: URLSessionWebSocketTask, decoder: JSONDecoder, route: TalkRoute
    ) async throws -> TalkResponse {
        guard case .string(let opening) = try await socket.receive() else { throw VillageError.invalidResponse }
        let status = try decoder.decode(TalkEvent.self, from: Data(opening.utf8))
        if status.type == "error" { throw VillageError.talk(status.code ?? "") }
        guard status.type == "ready", !turn.deferredTarget || status.deferredTarget == true
        else { throw VillageError.invalidResponse }

        let reader = Task { try await receive(socket, decoder: decoder, turn: turn, route: route) }
        defer { reader.cancel() }
        for await frame in turn.frames {
            try Task.checkCancellation()
            try await socket.send(.data(frame.bytes))
        }
        try Task.checkCancellation()
        try await socket.send(.string("finish"))
        turn.clock.sentAt = .now
        return try await reader.value
    }

    private func receive(
        _ socket: URLSessionWebSocketTask, decoder: JSONDecoder, turn: CapturedTalkTurn, route: TalkRoute
    ) async throws -> TalkResponse {
        var result = TalkResponse()
        while true {
            let message = try await socket.receive()
            try Task.checkCancellation()
            guard self.socket === socket else { throw CancellationError() }
            switch message {
            case .data(let data):
                guard data.count <= 1_000_000 else { throw VillageError.invalidResponse }
                result.audio = data
                turn.clock.audioReadyAt = .now
            case .string(let json):
                let event = try decoder.decode(TalkEvent.self, from: Data(json.utf8))
                switch event.type {
                case "partial":
                    if let text = event.text {
                        if turn.deferredTarget { unassignedText = text } else { currentTurn?.transcript = text }
                    }
                case "transcript":
                    result.source = event.source
                    result.spokenText = event.text ?? ""
                    let receivedAt = ContinuousClock.now
                    if turn.deferredTarget {
                        try await routeLanguageTurn(turn, response: result, route: route, socket: socket)
                    }
                    if !result.spokenText.isEmpty {
                        currentTurn?.transcript = result.spokenText
                        turn.clock.transcriptReadyAt = receivedAt
                    }
                    currentTurn?.detectedSource = event.source.flatMap(TalkLanguage.init(rawValue:))
                    currentTurn?.hasHindiText =
                        event.source == TalkLanguage.english.rawValue && TalkRoute.containsHindiText(result.spokenText)
                    saveDraft(turn)
                case "translation":
                    result.translatedText = event.text ?? ""
                    result.target = event.target
                    if event.target == route.output(for: turn.speaker).rawValue {
                        currentTurn?.translation = result.translatedText
                        turn.clock.translationReadyAt = .now
                        saveDraft(turn)
                    }
                case "done":
                    return result
                case "error":
                    let code = event.code ?? ""
                    if code == "CHOOSE_OTHER_LANGUAGE", route.isAlreadyInTarget(turn.speaker, source: result.source),
                        !result.spokenText.isEmpty
                    {
                        return result
                    }
                    if code == "SPEECH_UNAVAILABLE", !result.translatedText.isEmpty {
                        result.problem = code
                        return result
                    }
                    throw VillageError.talk(code)
                default:
                    break
                }
            @unknown default:
                throw VillageError.invalidResponse
            }
        }
    }

    private func routeLanguageTurn(
        _ turn: CapturedTalkTurn, response: TalkResponse, route: TalkRoute, socket: URLSessionWebSocketTask
    ) async throws {
        if turn.assignedSpeaker == nil {
            if let speaker = route.speakerCue(source: response.source, transcript: response.spokenText) {
                turn.applyLanguageCue(speaker)
            } else {
                unassignedText = response.spokenText
                speakerIssue = .ambiguousLanguage
                turn.speakerIssue = .ambiguousLanguage
                _ = try await turn.waitForSpeakerHint()
            }
        }
        try Task.checkCancellation()
        guard self.socket === socket, let speaker = turn.assignedSpeaker else { throw CancellationError() }
        if speakerIssue == .ambiguousLanguage { speakerIssue = nil }
        unassignedText = ""
        let target = route.output(for: speaker)
        currentTurn = makeTurnDetail(turn, speaker: speaker, target: target)
        try await socket.send(.string("target:\(target.rawValue)"))
    }

    private func display(
        _ result: TalkResponse, turn: CapturedTalkTurn, route: TalkRoute, api: VillageAPI, access: Enrollment
    ) async throws {
        let speaker = turn.speaker
        let output = route.output(for: speaker)
        if route.isAlreadyInTarget(speaker, source: result.source) {
            if speaker == .other, route.needsMixedEnglishTranslation(result.spokenText) {
                let pieces = result.spokenText.count <= 500 ? [result.spokenText] : Voices.chunks(result.spokenText)
                var translated: [String] = []
                for piece in pieces {
                    translated.append(try await api.translate(piece, source: nil, access: access, language: .english))
                }
                try Task.checkCancellation()
                let verified = translated.joined(separator: " ")
                if TalkRoute.words(in: verified) != TalkRoute.words(in: result.spokenText) {
                    currentTurn?.translation = verified
                    turn.clock.translationReadyAt = .now
                    let speech = TalkPlayback(text: verified, language: output, speaker: speaker)
                    schedulePlayback(speech, for: turn)
                    return
                }
            }
            replay = TalkPlayback(text: result.spokenText, language: output, speaker: speaker)
            return
        }
        guard result.target == output.rawValue else {
            failure = "The translation returned in a different language. Try the turn again."
            return
        }
        if let playback = result.playback(for: output, speaker: speaker) {
            schedulePlayback(playback, for: turn)
        } else if result.problem != nil {
            failure = VillageError.talk("SPEECH_UNAVAILABLE").localizedDescription
        }
    }

    private func schedulePlayback(_ playback: TalkPlayback, for turn: CapturedTalkTurn) {
        replay = playback
        var measured = playback
        if let id = currentTurn?.id {
            currentTurn?.timing = turn.clock.timing
            measured.timing = TalkPlaybackTiming(turnID: id, speechEndedAt: turn.clock.speechEndedAt)
        }
        pendingPlayback = measured
    }

    private func turnOutcome(_ result: TalkResponse, speaker: TalkSpeaker, route: TalkRoute) -> String {
        let hasTranslation = currentTurn?.translation.isEmpty == false
        if route.isAlreadyInTarget(speaker, source: result.source), !hasTranslation {
            return "Detected as output language · Caption"
        }
        if !hasTranslation { return result.problem ?? "No translation" }
        return result.audio == nil ? "Translated · iPhone voice" : "Translated"
    }

    private func playPending() {
        guard playbackTask == nil, let output = pendingPlayback else { return }
        if capturing != nil { return }
        pendingPlayback = nil
        let expected = generation
        let sessionActive = active
        playbackSpeaker = output.speaker
        playing = true
        playbackBlocksCapture = active && !mic.echoCancelled
        playbackTask = Task {
            guard generation == expected, !Task.isCancelled else { return }
            do {
                try await play(output, manageSession: !sessionActive) { [weak self] in
                    guard let self, self.generation == expected, !Task.isCancelled, let timing = output.timing else {
                        return
                    }
                    self.recordPlayback(timing)
                }
            } catch {
                if generation == expected, !Task.isCancelled {
                    failure = VillageError.talk("SPEECH_UNAVAILABLE").localizedDescription
                }
            }
            guard generation == expected, !Task.isCancelled else { return }
            playbackTask = nil
            playbackSpeaker = nil
            playing = false
            playbackBlocksCapture = false
            playPending()
            submitNext()
            stopIfDrained()
        }
    }

    private func play(_ output: TalkPlayback, manageSession: Bool, onStart: @escaping () -> Void) async throws {
        if let data = output.audio {
            do {
                try await audio.play(data, manageSession: manageSession, onStart: onStart)
                return
            } catch {
                try Task.checkCancellation()
                guard !output.text.isEmpty else { throw error }
            }
        }
        try await audio.speak(output.text, voice: output.language.voice, manageSession: manageSession, onStart: onStart)
    }

    private func stopIfDrained() {
        guard pauseReason != nil, capturing == nil else { return }
        if speakerIssue != nil, queued != nil {
            queued = nil
            queuedComplete = false
            speakerIssue = nil
        }
        guard queued == nil, serverTask == nil,
            playbackTask == nil, pendingPlayback == nil
        else { return }
        let reason = pauseReason
        stop()
        pauseReason = reason
    }

    private func record(_ turn: CapturedTalkTurn, outcome: String) {
        guard var detail = currentTurn else { return }
        detail.seconds = TalkTurnClock.seconds(from: turn.started, to: .now)
        let playbackStarted = detail.timing?.playbackStarted
        detail.timing = turn.clock.timing
        detail.timing?.playbackStarted = playbackStarted
        detail.outcome = outcome
        saveTurn(detail)
    }

    private func recordPlayback(_ timing: TalkPlaybackTiming) {
        let elapsed = TalkTurnClock.seconds(from: timing.speechEndedAt, to: .now)
        if currentTurn?.id == timing.turnID {
            guard currentTurn?.timing?.playbackStarted == nil else { return }
            currentTurn?.timing?.playbackStarted = elapsed
            return
        }
        guard let index = turnDetails.firstIndex(where: { $0.id == timing.turnID }),
            var measurement = turnDetails[index].timing, measurement.playbackStarted == nil
        else { return }
        measurement.playbackStarted = elapsed
        turnDetails[index].timing = measurement
        persist(turnDetails[index])
    }

    private func saveTurn(_ detail: TalkTurnDetail) {
        currentTurn = nil
        turnDetails.insert(detail, at: 0)
        persist(detail)
    }

    private func saveDraft(_ turn: CapturedTalkTurn) {
        currentTurn?.timing = turn.clock.timing
        guard var detail = currentTurn, detail.hasText else { return }
        detail.outcome = detail.translation.isEmpty ? "Translation not completed" : "Translation received"
        persist(detail)
    }

    private func persist(_ detail: TalkTurnDetail) {
        do {
            try conversationStore.save(detail, for: tester)
        } catch {
            historyFailure = "Couldn’t save a conversation turn on this iPhone."
        }
    }

    func stop() {
        discardActiveTurn(savingAs: "Stopped before turn completed")
        captureTask?.cancel()
        captureTask = nil
        timer?.cancel()
        timer = nil
        mic.stop()
        active = false
        microphoneReady = false
        pauseReason = nil
        nextSpeakerHint = nil
        retryBusyAfterReset = false
        access = nil
        api = nil
        voiceProfile = nil
    }

    private func discardActiveTurn(savingAs outcome: String?) {
        if let outcome, var draft = currentTurn, draft.hasText {
            draft.outcome = outcome
            saveTurn(draft)
        }
        currentTurn = nil
        generation = UUID()
        speakerTask?.cancel()
        speakerTask = nil
        serverTask?.cancel()
        serverTask = nil
        playbackTask?.cancel()
        playbackTask = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        capturing?.finish()
        capturing = nil
        queued?.finish()
        queued = nil
        languageTurn?.cancelSpeakerWait()
        languageTurn = nil
        unassignedText = ""
        pendingPlayback = nil
        playbackSpeaker = nil
        gate = TalkSpeechGate()
        audio.stop(deactivateSession: !active)
        recordingSpeaker = nil
        queuedSpeaker = nil
        queuedComplete = false
        checkingSpeaker = false
        speakerIssue = nil
        playbackBlocksCapture = false
        translating = false
        playing = false
    }

    func playAgain() {
        guard canReplay, pendingPlayback == nil, let replay else { return }
        pendingPlayback = replay
        playPending()
    }
}

struct LiveTalkView: View {
    let api: VillageAPI
    let access: Enrollment
    let language: ReaderLanguage
    @StateObject private var talk: TalkModel
    @State private var showVoiceProfile = false
    @State private var showTurnDetails = false
    @State private var confirmClear = false
    @State private var hasVoiceProfile = false
    @Environment(\.scenePhase) private var scene

    init(api: VillageAPI, access: Enrollment, language: ReaderLanguage, supportsDeferredTarget: Bool = false) {
        self.api = api
        self.access = access
        self.language = language
        _talk = StateObject(
            wrappedValue: TalkModel(tester: access.tester, supportsDeferredTarget: supportsDeferredTarget))
    }

    var body: some View {
        List {
            Section {
                if let failure = talk.historyFailure {
                    Text(failure).foregroundStyle(.secondary)
                }
                if !talk.unassignedText.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(language.label("Heard", "ಕೇಳಿದ್ದು")).font(.caption.weight(.semibold)).foregroundStyle(
                            .secondary)
                        Text(talk.unassignedText).textSelection(.enabled)
                    }
                } else if let current = talk.currentTurn, current.hasText {
                    conversationRow(current)
                } else if talk.turnDetails.isEmpty {
                    Text(language.label("Conversation turns will appear here.", "ಮಾತುಕತೆಯ ಪಠ್ಯ ಇಲ್ಲಿ ಕಾಣಿಸುತ್ತದೆ."))
                        .foregroundStyle(.secondary)
                }
                ForEach(talk.turnDetails) { turn in conversationRow(turn) }
            } header: {
                Text(language.label("Conversation", "ಮಾತುಕತೆ")).font(.headline)
            }
        }
        .listStyle(.plain)
        .safeAreaInset(edge: .top, spacing: 0) { talkToolbar }
        .navigationTitle(language.label("Live Talk", "ನೇರ ಮಾತುಕತೆ"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { talkOptions }
        }
        .alert(
            language.label("Clear conversation?", "ಮಾತುಕತೆಯನ್ನು ಅಳಿಸುವುದೇ?"),
            isPresented: $confirmClear
        ) {
            Button(language.label("Clear conversation", "ಮಾತುಕತೆಯನ್ನು ಅಳಿಸಿ"), role: .destructive) {
                talk.clearConversation()
            }
            Button(language.label("Cancel", "ರದ್ದುಮಾಡಿ"), role: .cancel) {}
        } message: {
            Text(
                language.label(
                    "This deletes the saved conversation from this iPhone.",
                    "ಇದು ಈ ಐಫೋನ್‌ನಲ್ಲಿ ಉಳಿಸಿದ ಮಾತುಕತೆಯನ್ನು ಅಳಿಸುತ್ತದೆ."))
        }
        .sheet(isPresented: $showVoiceProfile, onDismiss: loadVoiceProfile) {
            VoiceProfileView(tester: access.tester, language: language)
        }
        .sheet(isPresented: $showTurnDetails) {
            NavigationStack {
                List {
                    latencySummary(.mine)
                    latencySummary(.other)
                    ForEach(talk.turnDetails) { detail in turnDetailRow(detail) }
                }
                .navigationTitle(language.label("Turn details", "ಮಾತಿನ ವಿವರಗಳು"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(language.label("Done", "ಆಯಿತು")) { showTurnDetails = false }
                    }
                }
            }
        }
        .onAppear {
            talk.loadConversation()
            loadVoiceProfile()
        }
        .onDisappear { talk.stop() }
        .onChange(of: scene) { _, phase in if phase == .background { talk.stop() } }
    }

    private func loadVoiceProfile() { hasVoiceProfile = VoiceProfileStore.load(for: access.tester) != nil }

    private var talkOptions: some View {
        Menu {
            Section {
                Picker(
                    language.label("Translate for me", "ನನಗಾಗಿ ಅನುವಾದಿಸಿ"),
                    selection: $talk.route.translateForMe
                ) {
                    ForEach(TalkLanguage.allCases.filter { $0 != .automatic }) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.menu)
                Picker(selection: $talk.route.speakToThem) {
                    ForEach(TalkLanguage.allCases) { option in
                        Text(option == .automatic ? autoReplyLabel : option.title).tag(option)
                    }
                } label: {
                    Text(language.label("Speak to them", "ಅವರೊಂದಿಗೆ ಮಾತನಾಡಿ"))
                }
                .pickerStyle(.menu)
                Picker(language.label("Turn timing", "ಮಾತಿನ ಸಮಯ"), selection: $talk.pace) {
                    ForEach(TalkPace.allCases) { pace in
                        Text(pace.title(language)).tag(pace)
                    }
                }
                .pickerStyle(.menu)
                Button(
                    hasVoiceProfile
                        ? language.label("Voice profile", "ಧ್ವನಿ ಪ್ರೊಫೈಲ್")
                        : language.label("Set up my voice", "ನನ್ನ ಧ್ವನಿ ಸೆಟಪ್"),
                    systemImage: "waveform"
                ) {
                    showVoiceProfile = true
                }
                .disabled(talk.active || talk.playing)
            }
            Section {
                Button(language.label("Replay last translation", "ಕೊನೆಯ ಅನುವಾದ ಮತ್ತೆ ಕೇಳಿ"), systemImage: "speaker.wave.2") {
                    talk.playAgain()
                }
                .disabled(!talk.canReplay)
                Button(language.label("Turn details", "ಮಾತಿನ ವಿವರಗಳು"), systemImage: "list.bullet") {
                    showTurnDetails = true
                }
                .disabled(talk.turnDetails.isEmpty)
            }
        } label: {
            Label(language.label("Talk options", "ಮಾತುಕತೆ ಆಯ್ಕೆಗಳು"), systemImage: "ellipsis")
        }
    }

    private var autoReplyLabel: String {
        let reply = (talk.route.lastHeardLanguage ?? .hindi).title
        return language.label("Auto · currently \(reply)", "ಸ್ವಯಂ · ಸದ್ಯಕ್ಕೆ \(reply)")
    }

    private func turnDetailRow(_ detail: TalkTurnDetail) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            let role = detail.speaker.title(language)
            let choice =
                if detail.usedSpeakerHint == true {
                    language.label("Speaker hint", "ಮಾತುಗಾರರ ಸುಳಿವು")
                } else if detail.usedLanguageCue == true {
                    language.label("Language cue", "ಭಾಷೆಯ ಸುಳಿವು")
                } else if detail.manual {
                    language.label("Manual", "ಹಸ್ತಚಾಲಿತ")
                } else if detail.usedVoiceProfile {
                    detail.speaker == .mine
                        ? language.label("Matched voice profile", "ಧ್ವನಿ ಪ್ರೊಫೈಲ್ ಹೊಂದಿಕೆಯಾಗಿದೆ")
                        : language.label("Voice differed from profile", "ಧ್ವನಿ ಪ್ರೊಫೈಲ್‌ಗಿಂತ ಭಿನ್ನವಾಗಿದೆ")
                } else if detail.usedLastSpeaker == true {
                    language.label("Last speaker · voice not confirmed", "ಕೊನೆಯ ಮಾತುಗಾರ · ಧ್ವನಿ ದೃಢಪಟ್ಟಿಲ್ಲ")
                } else {
                    language.label("Turn order", "ಮಾತಿನ ಕ್ರಮ")
                }
            Text("\(role) · \(choice)").font(.subheadline.weight(.semibold))
            if let issue = detail.speakerIssue {
                Text(issue.reason(language)).font(.caption).foregroundStyle(.secondary)
            }
            let source = detail.source?.title ?? language.label("Language unknown", "ಭಾಷೆ ತಿಳಿದಿಲ್ಲ")
            Text("\(source) → \(detail.target.title)")
            if detail.hasHindiText, let detected = detail.detectedSource {
                Text(
                    language.label(
                        "Speech recognition reported \(detected.title)",
                        "ಮಾತಿನ ಗುರುತಿಸುವಿಕೆಯ ಭಾಷೆ \(detected.title)")
                )
                .font(.caption).foregroundStyle(.secondary)
            }
            let duration = detail.seconds.map { " · \($0.formatted(.number.precision(.fractionLength(1)))) s" } ?? ""
            Text(detail.outcome + duration).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            if let timing = detail.timing {
                turnTiming(timing)
            }
        }
    }

    @ViewBuilder private func latencySummary(_ speaker: TalkSpeaker) -> some View {
        let samples = talk.turnDetails.lazy.filter { $0.speaker == speaker }
            .compactMap { $0.timing?.playbackStarted }.prefix(20)
        if let summary = TalkLatencySummary(samples: Array(samples)) {
            VStack(alignment: .leading, spacing: 4) {
                Text(
                    language.label(
                        "\(speaker.title(language)) · Speech end to playback",
                        "\(speaker.title(language)) · ಮಾತಿನ ಅಂತ್ಯದಿಂದ ಧ್ವನಿವರೆಗೆ")
                )
                .font(.subheadline.weight(.semibold))
                let typical = secondsLabel(summary.median)
                let tail = summary.p95.map { " · p95 \(secondsLabel($0))" } ?? ""
                Text(
                    language.label(
                        "Median \(typical)\(tail) · \(summary.count) turns",
                        "ಮಧ್ಯಕ \(typical)\(tail) · \(summary.count) ಮಾತುಗಳು")
                )
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }

    private func turnTiming(_ timing: TalkTurnTiming) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(language.label("After speech ends", "ಮಾತು ಮುಗಿದ ನಂತರ")).fontWeight(.semibold)
            timingValue(language.label("Turn closed", "ಮಾತು ಮುಕ್ತಾಯ"), timing.captureFinished)
            timingValue(language.label("Sent", "ಕಳುಹಿಸಲಾಗಿದೆ"), timing.sent)
            timingValue(language.label("Transcript ready", "ಮಾತಿನ ಪಠ್ಯ ಸಿದ್ಧ"), timing.transcriptReady)
            timingValue(language.label("Translation ready", "ಅನುವಾದ ಸಿದ್ಧ"), timing.translationReady)
            timingValue(language.label("Audio received", "ಧ್ವನಿ ಬಂದಿದೆ"), timing.audioReady)
            timingValue(language.label("Playback started", "ಧ್ವನಿ ಆರಂಭ"), timing.playbackStarted)
        }
        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
    }

    @ViewBuilder private func timingValue(_ title: String, _ seconds: Double?) -> some View {
        if let seconds {
            LabeledContent(title, value: secondsLabel(seconds))
        }
    }

    private func secondsLabel(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.fractionLength(1)))) s"
    }

    private func conversationRow(_ turn: TalkTurnDetail) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(turn.speaker.title(language)).font(.subheadline.weight(.semibold))
            if !turn.translation.isEmpty {
                let translationLabel = language.label("Translation", "ಅನುವಾದ")
                Text("\(translationLabel) · \(turn.target.title)")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(turn.translation).textSelection(.enabled)
            }
            if !turn.transcript.isEmpty {
                let heard = language.label("Heard", "ಕೇಳಿದ್ದು")
                Text([heard, turn.source?.title].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(turn.transcript).textSelection(.enabled)
            }
            if turn.translation.isEmpty, !turn.outcome.isEmpty {
                Text(turn.outcome).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    private var talkToolbar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    if talk.active { talk.stop() } else { talk.start(api: api, access: access) }
                } label: {
                    ReaderControlLabel(
                        title: talk.active ? language.label("Stop", "ನಿಲ್ಲಿಸಿ") : language.label("Start", "ಪ್ರಾರಂಭಿಸಿ"),
                        symbol: talk.active ? "stop.fill" : "mic.fill"
                    )
                }
                .buttonStyle(ReaderControlStyle(selected: talk.active))
                Button {
                    talk.reset()
                } label: {
                    ReaderControlLabel(title: language.label("Reset", "ಮತ್ತೆ ಹೊಂದಿಸಿ"), symbol: "arrow.clockwise")
                }
                .disabled(!talk.canReset)
                .accessibilityHint(
                    language.label(
                        "Starts the next turn fresh and keeps your conversation.",
                        "ಮಾತುಕತೆಯನ್ನು ಉಳಿಸಿ ಮುಂದಿನ ಮಾತನ್ನು ಹೊಸದಾಗಿ ಪ್ರಾರಂಭಿಸುತ್ತದೆ."))
                Button {
                    confirmClear = true
                } label: {
                    ReaderControlLabel(title: language.label("Clear", "ಅಳಿಸಿ"), symbol: "trash")
                }
                .disabled(!talk.canClearConversation)
                .accessibilityLabel(language.label("Clear conversation", "ಮಾತುಕತೆಯನ್ನು ಅಳಿಸಿ"))
                Button {
                    talk.finishSpeaking()
                } label: {
                    ReaderControlLabel(title: language.label("Done speaking", "ಮಾತು ಮುಗಿದಿದೆ"), symbol: "arrow.up.circle")
                }
                .disabled(talk.recordingSpeaker == nil)
            }
            .buttonStyle(ReaderControlStyle())
            speakerControls
            if talk.active {
                Text(status).accessibilityAddTraits(.updatesFrequently)
            } else if let pause = talk.pauseReason {
                Text(pause.message(language))
            }
            if let failure = talk.failure { Text(failure) }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var speakerControls: some View {
        VStack(spacing: 6) {
            Picker(
                language.label("Speaker mode", "ಮಾತುಗಾರರ ಮೋಡ್"),
                selection: Binding(get: { talk.mode }, set: talk.setMode)
            ) {
                ForEach(TalkMode.allCases) { mode in
                    Text(mode.title(language)).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            if talk.isAutomatic, talk.speakerIssue == nil {
                speakerHintMenu
            } else {
                HStack(spacing: 6) {
                    ForEach(TalkSpeaker.allCases) { speaker in
                        let selected = !talk.isAutomatic && talk.speakerOrder.choice.speaker == speaker
                        Button {
                            if talk.isAutomatic {
                                talk.hintSpeaker(speaker)
                            } else {
                                talk.chooseManualSpeaker(speaker)
                            }
                        } label: {
                            ReaderControlLabel(title: speaker.title(language), symbol: speakerSymbol(speaker))
                        }
                        .buttonStyle(ReaderControlStyle(selected: selected))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(language.label("Speaker", "ಮಾತುಗಾರ"))
    }

    private var speakerHintMenu: some View {
        Menu {
            ForEach(TalkSpeaker.allCases) { speaker in
                Button(speaker.title(language), systemImage: speakerSymbol(speaker)) { talk.hintSpeaker(speaker) }
            }
            if talk.nextSpeakerHint != nil {
                Button(language.label("Clear hint", "ಸುಳಿವು ಅಳಿಸಿ"), systemImage: "xmark") { talk.clearSpeakerHint() }
            }
        } label: {
            let nextTurnTitle = talk.nextSpeakerHint.map { hint in
                let speaker = hint.title(language)
                return language.label("Next turn · \(speaker)", "ಮುಂದಿನ ಮಾತು · \(speaker)")
            }
            ReaderControlLabel(
                title: nextTurnTitle ?? language.label("Speaker hint", "ಮಾತುಗಾರರ ಸುಳಿವು"),
                symbol: "person.wave.2")
        }
        .buttonStyle(ReaderControlStyle(selected: talk.nextSpeakerHint != nil))
        .accessibilityHint(
            language.label("Applies to one turn.", "ಒಂದು ಮಾತಿಗೆ ಅನ್ವಯಿಸುತ್ತದೆ."))
    }

    private func speakerSymbol(_ speaker: TalkSpeaker) -> String {
        speaker == .mine ? "person.fill" : "person.wave.2"
    }

    private var status: String {
        if !talk.microphoneReady { return language.label("Starting microphone…", "ಮೈಕ್ ಪ್ರಾರಂಭವಾಗುತ್ತಿದೆ…") }
        if let issue = talk.speakerIssue {
            let instruction = language.label("Choose Me or Other person.", "ನಾನು ಅಥವಾ ಇನ್ನೊಬ್ಬರನ್ನು ಆಯ್ಕೆಮಾಡಿ.")
            return issue.reason(language) + " " + instruction
        }
        if talk.waitingForOutgoingAudio {
            return talk.playing
                ? language.label("Playing your translation…", "ನಿಮ್ಮ ಅನುವಾದ ಕೇಳಿಸುತ್ತಿದೆ…")
                : language.label("Preparing your translation…", "ನಿಮ್ಮ ಅನುವಾದ ಸಿದ್ಧವಾಗುತ್ತಿದೆ…")
        }
        if talk.playbackBlocksCapture {
            return language.label(
                "Playing translation. Listening resumes after playback.",
                "ಅನುವಾದ ಕೇಳಿಸುತ್ತಿದೆ. ಬಳಿಕ ಕೇಳಲು ಪ್ರಾರಂಭಿಸುತ್ತದೆ.")
        }
        if talk.checkingSpeaker {
            return language.label("Checking speaker…", "ಮಾತುಗಾರರನ್ನು ಗುರುತಿಸುತ್ತಿದೆ…")
        }
        if talk.isListeningWithoutSpeaker {
            return language.label("Listening…", "ಕೇಳುತ್ತಿದೆ…")
        }
        if talk.queuedComplete, let speaker = talk.queuedSpeaker {
            return language.label(
                "Reply queued · \(speaker.title(language))", "ಉತ್ತರ ಸರದಿಯಲ್ಲಿದೆ · \(speaker.title(language))")
        }
        if let speaker = talk.recordingSpeaker {
            return language.label("Listening · \(speaker.title(language))", "ಕೇಳುತ್ತಿದೆ · \(speaker.title(language))")
        }
        if talk.draining {
            return language.label("Finishing this conversation…", "ಮಾತುಕತೆ ಮುಕ್ತಾಯವಾಗುತ್ತಿದೆ…")
        }
        if talk.playing {
            return language.label("Playing translation · Listening", "ಅನುವಾದ ಕೇಳಿಸುತ್ತಿದೆ · ಕೇಳುತ್ತಿದೆ")
        }
        if talk.translating { return language.label("Translating · Listening", "ಅನುವಾದಿಸುತ್ತಿದೆ · ಕೇಳುತ್ತಿದೆ") }
        if talk.mode == .auto {
            return language.label("Listening · Auto", "ಕೇಳುತ್ತಿದೆ · ಸ್ವಯಂ")
        }
        if talk.mode == .voiceCheck {
            return hasVoiceProfile
                ? language.label("Listening · Voice Check", "ಕೇಳುತ್ತಿದೆ · ಧ್ವನಿ ಪರಿಶೀಲನೆ")
                : language.label("Set up a voice profile in Talk options", "ಮಾತುಕತೆ ಆಯ್ಕೆಗಳಲ್ಲಿ ಧ್ವನಿ ಪ್ರೊಫೈಲ್ ರಚಿಸಿ")
        }
        let next = talk.speakerOrder.next.title(language)
        return language.label("Listening · \(next)", "ಕೇಳುತ್ತಿದೆ · \(next)")
    }
}
