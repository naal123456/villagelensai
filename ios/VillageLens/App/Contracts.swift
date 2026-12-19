import CoreGraphics
import Foundation
import NaturalLanguage

enum ReaderLanguage: String, CaseIterable, Identifiable {
    case kannada = "kn"
    case english = "en"
    var id: String { rawValue }
    var name: String { self == .kannada ? "ಕನ್ನಡ" : "English" }
    var voice: String { self == .kannada ? "kn-IN" : "en-IN" }
    func label(_ english: String, _ kannada: String) -> String {
        self == .kannada ? kannada : english
    }

    static func preferred(for tester: String?, defaults: UserDefaults) -> Self {
        guard let tester, let value = defaults.string(forKey: preferenceKey(for: tester)),
            let language = Self(rawValue: value)
        else { return .english }
        return language
    }

    func save(for tester: String, defaults: UserDefaults) {
        defaults.set(rawValue, forKey: Self.preferenceKey(for: tester))
    }

    private static func preferenceKey(for tester: String) -> String { "reader-language.\(tester)" }
}

enum AnalysisMode: String, CaseIterable, Identifiable {
    case instant, think, advanced

    var id: String { rawValue }

    func title(_ language: ReaderLanguage) -> String {
        switch self {
        case .instant: language.label("Instant", "ತಕ್ಷಣ")
        case .think: language.label("Think", "ಚಿಂತನೆ")
        case .advanced: language.label("Advanced", "ಸುಧಾರಿತ")
        }
    }
}

enum SourceLanguage: String, CaseIterable, Identifiable {
    case automatic = ""
    case spanish = "es-ES"
    case catalan = "ca-ES"
    case portuguese = "pt-PT"
    case arabic = "ar-XA"
    case french = "fr-FR"
    var id: String { rawValue }
    var displayName: String { self == .automatic ? "Auto" : name }
    var name: String {
        switch self {
        case .automatic: "Auto · ಕನ್ನಡ / English"
        case .spanish: "Español"
        case .catalan: "Català"
        case .portuguese: "Português"
        case .arabic: "العربية"
        case .french: "Français"
        }
    }
}

struct ImageBox: Codable, Equatable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    func scaled(from source: ImageDimensions, into size: CGSize) -> CGRect? {
        guard source.width > 0, source.height > 0, width > 0, height > 0,
            [x, y, width, height].allSatisfy(\.isFinite)
        else { return nil }
        let visible = CGRect(x: x, y: y, width: width, height: height)
            .intersection(CGRect(x: 0, y: 0, width: source.width, height: source.height))
        guard !visible.isNull, !visible.isEmpty else { return nil }
        let scaleX = size.width / source.width
        let scaleY = size.height / source.height
        return CGRect(
            x: visible.minX * scaleX, y: visible.minY * scaleY,
            width: visible.width * scaleX, height: visible.height * scaleY)
    }
}

struct ImageDimensions: Decodable {
    let width: Double
    let height: Double
}

struct ReadingRegion: Decodable {
    let text: String
    let box: ImageBox?
    let language: String?
    var id: String? = nil
    var lineId: String? = nil
}

struct SceneRegion: Decodable {
    let box: ImageBox?
    let name: String?
    let nameKn: String?
    let textKn: String?
    let purposeKn: String?
    let lineIds: [String]?
    var title: String { nameKn ?? name ?? "" }
    var reading: String {
        [textKn, nameKn, purposeKn].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
    }
}

struct ExplanationPassage: Equatable {
    let text: String
    let box: ImageBox?
}

struct PrimaryText: Decodable {
    let detected: Bool?
    let box: ImageBox?
}

struct CalendarReading: Decodable {
    let detected: Bool?
    let dateGridBox: ImageBox?
}

struct VerifiedRegion: Decodable {
    let box: ImageBox
    let spokenEn: String?
    let spokenKn: String

    func reading(in language: ReaderLanguage) -> ReadingRegion {
        ReadingRegion(text: language == .english ? spokenEn ?? spokenKn : spokenKn, box: box, language: nil)
    }
}

struct TextMeaning: Decodable {
    let source: String?
    let translationKn: String?
}

struct Reading: Decodable {
    let captureId: String?
    let captureCode: String?
    let imageSize: ImageDimensions?
    let imageUrl: String?
    let retained: Bool?
    let words: [ReadingRegion]?
    let lines: [ReadingRegion]?
    let sourceLanguage: String?
    let text: String?
    let sceneType: String?
    let whatIsItKn: String?
    let summaryKn: String?
    let briefSpokenKn: String?
    let detailedSpokenKn: String?
    let importantPointsKn: [String]?
    let uncertaintyKn: String?
    let warningKn: String?
    let materialDisagreementKn: String?
    let qualityValidated: Bool?
    let consensusValidated: Bool?
    let objects: [SceneRegion]?
    let spokenSections: [SceneRegion]?
    let primaryText: PrimaryText?
    let calendar: CalendarReading?
    let transcriptionKn: [SceneRegion]?
    let verifiedRegions: [VerifiedRegion]?
    let translations: [TextMeaning]?

    var explanation: String? {
        [detailedSpokenKn, briefSpokenKn, summaryKn].compactMap { $0 }
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    static func bestExplanation(stages: [Int: Reading], initial: Reading?) -> Reading? {
        let review = stages[4]?.consensusValidated == true ? stages[4] : nil
        let candidates = [review, stages[3], stages[2], initial].compactMap { $0 }
        return candidates.first { $0.hasDetail } ?? candidates.first { !$0.passages.isEmpty }
    }

    var hasDetail: Bool {
        Self.nonempty(detailedSpokenKn) != nil || (spokenSections ?? []).contains { Self.nonempty($0.textKn) != nil }
    }

    var passages: [ExplanationPassage] {
        let introduction = Self.nonempty(briefSpokenKn) ?? Self.nonempty(whatIsItKn)
        var sections = (spokenSections ?? []).compactMap { section -> ExplanationPassage? in
            guard let text = Self.nonempty(section.textKn) else { return nil }
            return ExplanationPassage(text: text, box: section.box)
        }
        if !sections.isEmpty, let introduction {
            let rest = sections.filter { introduction.range(of: $0.text, options: .caseInsensitive) == nil }
            if !rest.isEmpty {
                sections = [ExplanationPassage(text: introduction, box: nil)] + rest
            } else if let detail = Self.nonempty(detailedSpokenKn), detail != introduction {
                sections = [ExplanationPassage(text: detail, box: nil)]
            }
        }
        if !sections.isEmpty { return sections }
        guard let text = explanation ?? introduction else { return [] }
        return [ExplanationPassage(text: text, box: nil)]
    }

    func objectRegions(in dimensions: ImageDimensions, language: ReaderLanguage) -> [ReadingRegion] {
        var targets = (objects ?? []).compactMap { object -> ReadingRegion? in
            guard let box = object.box, let description = Self.nonempty(object.reading) else { return nil }
            return ReadingRegion(text: description, box: box, language: nil)
        }
        if primaryText?.detected == true, let box = primaryText?.box {
            targets.append(
                ReadingRegion(
                    text: language.label(
                        "Main text. This area contains the main text of the image.",
                        "ಮುಖ್ಯ ಪಠ್ಯ. ಚಿತ್ರದ ಮುಖ್ಯ ಬರಹ ಈ ಭಾಗದಲ್ಲಿದೆ."),
                    box: box, language: nil))
        }
        if calendar?.detected == true, let box = calendar?.dateGridBox {
            targets.append(
                ReadingRegion(
                    text: language.label(
                        "Calendar dates. This is the monthly date grid.",
                        "ಕ್ಯಾಲೆಂಡರ್ ದಿನಾಂಕಗಳು. ಇದು ತಿಂಗಳ ದಿನಾಂಕಗಳ ಪಟ್ಟಿ."),
                    box: box, language: nil))
        }
        return targets.filter { region in
            guard let box = region.box, box.width > 0, box.height > 0 else { return false }
            return box.width < dimensions.width * 0.92 || box.height < dimensions.height * 0.92
        }.sorted { ($0.box?.area ?? 0) > ($1.box?.area ?? 0) }
    }

    private static func nonempty(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}

struct GalleryItem: Decodable, Identifiable {
    let id: String
    let label: String
    let kind: String
    let imageUrl: String
    let resultUrl: String?
    let result: Reading?
    let captureCode: String?
    let testerId: String?
    let stage1: Reading?
    let stage2: Reading?
    let stage3: Reading?
    let stage4: Reading?
    var stages: [Int: Reading] {
        [1: stage1, 2: stage2, 3: stage3, 4: stage4].compactMapValues { $0 }
    }
}

struct GalleryResponse: Decodable {
    let items: [GalleryItem]
    let reviewMode: Bool
}

struct StageReading: Decodable { let result: Reading }
struct Translation: Decodable { let translationKn: String }
struct Answer: Decodable {
    let question: String
    let answerKn: String
    let evidence: [SceneRegion]?
    let warningKn: String?
    let uncertaintyKn: String?
    let photoCount: Int?
    let analysisMode: String?
}
struct QuestionTurn: Codable, Identifiable {
    var id: UUID = UUID()
    let question: String
    let answerKn: String
    enum CodingKeys: String, CodingKey { case question, answerKn }
}
struct TalkConfig: Decodable {
    let enabled: Bool
    let deferredTarget: Bool?
}

struct LiveCameraConfig: Decodable {
    let enabled: Bool
    let sessionSeconds: Int
    let analysisModes: [String]?
}

struct LiveCameraAnswer: Decodable {
    let sdp: String
}

struct TalkEvent: Decodable {
    let type: String
    let text: String?
    let source: String?
    let target: String?
    let code: String?
    let deferredTarget: Bool?
}

struct Enrollment: Codable, Equatable {
    let tester: String
    let cookie: String
    let expiry: Date
    static let testers = (1...10).map { "a\($0)" }

    static func invitation(from text: String, origin: URL) -> String? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: input),
            parts.scheme == origin.scheme, parts.host == origin.host, parts.port == origin.port,
            parts.user == nil, parts.password == nil, let fragment = parts.fragment
        else { return nil }
        var query = URLComponents()
        query.percentEncodedQuery = parts.percentEncodedFragment ?? fragment
        let token = query.queryItems?.first { $0.name == "enroll" }?.value
        guard let token, let tester = token.split(separator: ".").first,
            testers.contains(String(tester)),
            token.range(of: #"^a(?:10|[1-9])\.[A-Za-z0-9_-]{43}$"#, options: .regularExpression) != nil
        else { return nil }
        return token
    }
}

enum VillageError: LocalizedError {
    case enrollment, expired, invalidResponse, unavailable, invalidImage, microphone, camera, translationIncomplete
    case photoQuestionUnavailable, analysisModeUnavailable
    case photoGroupTooLarge, photoGroupUnavailable
    case talk(String)

    var errorDescription: String? {
        switch self {
        case .enrollment: "Check the tester and access code or use a valid VillageLens invitation."
        case .expired: "Your access expired. Ask your helper to sign in again."
        case .invalidResponse: "VillageLens sent an unexpected response. Try again."
        case .unavailable: "VillageLens couldn’t complete this request. Try again."
        case .invalidImage: "This photo couldn’t be opened. Choose another photo."
        case .microphone: "Allow microphone access in Settings to use this feature."
        case .camera: "Allow camera access in Settings, or choose a photo."
        case .translationIncomplete: "The translation was incomplete. Try a shorter passage."
        case .photoQuestionUnavailable: "Photo questions are unavailable on this server."
        case .analysisModeUnavailable: "This analysis mode isn’t available on this server yet."
        case .photoGroupTooLarge: "These photos are too large to send together."
        case .photoGroupUnavailable: "Analyzing several photos together isn’t available on this server yet."
        case .talk("TALK_BUSY"): "Live Talk is busy. Try again in a moment."
        case .talk("NO_SPEECH"): "No speech was heard. Try a full phrase."
        case .talk("LANGUAGE_UNDETECTED"): "Couldn’t identify that turn. Try a full phrase."
        case .talk("SPEAKER_NOT_CHOSEN"): "That turn expired before you chose a speaker."
        case .talk("SPEECH_UNAVAILABLE"): "The translation is ready. Audio is unavailable."
        case .talk("CHOOSE_OTHER_LANGUAGE"): "Choose a language for your reply."
        case .talk: "Live Talk was interrupted. Try again."
        }
    }
}

struct DemoReading: Decodable {
    struct Word: Decodable {
        let text: String
        let polygon: [[Double]]
        let line: Int
        var region: ReadingRegion {
            let points = polygon.filter { $0.count == 2 }
            let xs = points.map { $0[0] }
            let ys = points.map { $0[1] }
            guard let x = xs.min(), let y = ys.min(), let maxX = xs.max(), let maxY = ys.max() else {
                return ReadingRegion(text: text, box: nil, language: nil)
            }
            return ReadingRegion(
                text: text, box: ImageBox(x: x, y: y, width: maxX - x, height: maxY - y),
                language: nil)
        }
    }
    struct Object: Decodable {
        struct Recognition: Decodable { let textCandidate: String? }
        let kind: String
        let box: ImageBox
        let recognition: Recognition?
    }
    let words: [Word]?
    let objects: [Object]?
    let imageSize: ImageDimensions?
    let reference: ImageDimensions?

    var regions: [ReadingRegion] {
        if let words { return words.map(\.region) }
        return (objects ?? []).compactMap { item in
            guard let text = item.recognition?.textCandidate, !text.isEmpty else { return nil }
            return ReadingRegion(text: text, box: item.box, language: nil)
        }
    }

    var lines: [ReadingRegion] {
        guard let words else { return regions }
        let groups = Dictionary(grouping: words, by: \.line)
        return groups.keys.sorted().compactMap { key in
            guard let row = groups[key] else { return nil }
            let boxes = row.compactMap { $0.region.box }
            let x = boxes.map(\.x).min() ?? 0
            let y = boxes.map(\.y).min() ?? 0
            let right = boxes.map { $0.x + $0.width }.max() ?? x
            let bottom = boxes.map { $0.y + $0.height }.max() ?? y
            return ReadingRegion(
                text: row.map(\.text).joined(separator: " "),
                box: ImageBox(x: x, y: y, width: right - x, height: bottom - y), language: nil)
        }
    }
}

enum ReaderStageState: Equatable {
    case pending, local, available, failed, reviewAvailable, consensus, inconclusive

    static func status(
        _ stage: Int, initial: Bool, stages: [Int: Reading],
        failures: Set<Int>
    ) -> Self {
        if stage == 4 {
            if let review = stages[4] { return review.consensusValidated == true ? .consensus : .inconclusive }
            if failures.contains(4) { return .failed }
            return stages[3] == nil ? .pending : .reviewAvailable
        }
        if stages[stage] != nil { return .available }
        if stage == 1 && initial { return .local }
        return failures.contains(stage) ? .failed : .pending
    }
}

struct ReadingClock {
    let startedAt: Date
    private(set) var endedAt: Date?

    mutating func finish(at date: Date) {
        if endedAt == nil { endedAt = date }
    }

    func seconds(at date: Date) -> Int {
        max(0, Int((endedAt ?? date).timeIntervalSince(startedAt)))
    }
}

enum Voices {
    static func language(for text: String, suggested: String?, fallback: ReaderLanguage) -> String {
        if let suggested, !suggested.isEmpty, suggested != "en-US" {
            return suggested == "zh-CN" ? "cmn-CN" : suggested
        }
        let ranges: [(ClosedRange<UInt32>, String)] = [
            (0x0c80...0x0cff, "kn-IN"), (0x0b80...0x0bff, "ta-IN"), (0x0c00...0x0c7f, "te-IN"),
            (0x0d00...0x0d7f, "ml-IN"), (0x0900...0x097f, "hi-IN"),
            (0x0600...0x06ff, "ur-IN"), (0x4e00...0x9fff, "cmn-CN"),
        ]
        for (range, voice) in ranges where text.unicodeScalars.contains(where: { range.contains($0.value) }) {
            return voice
        }
        if text.unicodeScalars.contains(where: { (65...90).contains($0.value) || (97...122).contains($0.value) }) {
            return "en-IN"
        }
        return fallback.voice
    }

    static func forPhoto(
        _ text: String, context: String, choice: SourceLanguage,
        region: String?, capture: String?, fallback: ReaderLanguage
    ) -> String {
        let inferredScript = language(for: text, suggested: nil, fallback: .english)
        if inferredScript != "en-IN" {
            if inferredScript == "ur-IN", choice == .arabic || region == "ar-XA" || capture == "ar-XA" {
                return "ar-XA"
            }
            return inferredScript
        }
        if choice != .automatic, choice != .arabic { return choice.rawValue }
        let evidence = text.split(whereSeparator: \.isWhitespace).count >= 4 ? text : context
        if let detected = detectedLatinLanguage(evidence) { return detected }
        if let region, SourceLanguage(rawValue: region) != .automatic,
            SourceLanguage(rawValue: region) != nil, region != "ar-XA"
        {
            return region
        }
        if let capture, SourceLanguage(rawValue: capture) != .automatic,
            SourceLanguage(rawValue: capture) != nil, capture != "ar-XA"
        {
            return capture
        }
        return language(for: text, suggested: nil, fallback: fallback)
    }

    private static func detectedLatinLanguage(_ evidence: String) -> String? {
        let text = String(evidence.prefix(1200))
        guard text.split(whereSeparator: \.isWhitespace).count >= 4,
            text.unicodeScalars.filter({ CharacterSet.letters.contains($0) }).count >= 16
        else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let guesses = recognizer.languageHypotheses(withMaximum: 2).sorted { $0.value > $1.value }
        guard let best = guesses.first, best.value >= 0.62,
            best.value - (guesses.dropFirst().first?.value ?? 0) >= 0.22
        else { return nil }
        switch best.key {
        case .english: return "en-IN"
        case .french: return "fr-FR"
        case .spanish: return "es-ES"
        case .catalan: return "ca-ES"
        case .portuguese: return "pt-PT"
        default: return nil
        }
    }

    static func chunks(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for word in text.split(whereSeparator: \.isWhitespace) {
            if current.count + word.count + 1 > 350, !current.isEmpty {
                result.append(current)
                current = ""
            }
            var remainder = word[...]
            while remainder.count > 350 {
                result.append(String(remainder.prefix(350)))
                remainder = remainder.dropFirst(350)
            }
            if !current.isEmpty { current.append(" ") }
            current += remainder
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}

extension ImageBox {
    var area: Double { width * height }

    func containsCenter(of box: ImageBox) -> Bool {
        let centerX = box.x + box.width / 2
        let centerY = box.y + box.height / 2
        return centerX >= x && centerX <= x + width && centerY >= y && centerY <= y + height
    }

    func overlap(with other: ImageBox) -> Double {
        let overlapWidth = max(0, min(x + width, other.x + other.width) - max(x, other.x))
        let overlapHeight = max(0, min(y + height, other.y + other.height) - max(y, other.y))
        let smaller = min(width * height, other.width * other.height)
        return smaller > 0 ? overlapWidth * overlapHeight / smaller : 0
    }
}
