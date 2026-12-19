import AVFoundation
import SwiftUI

struct ReaderDocument {
    let id: String
    let label: String
    let image: UIImage
    let initial: Reading?
    let demo: DemoReading?
    let retained: Bool
    var jpeg: Data?
    var stages: [Int: Reading]
    var failures: Set<Int> = []
    var conversation: [QuestionTurn] = []

    var dimensions: ImageDimensions {
        initial?.imageSize ?? demo?.imageSize ?? demo?.reference
            ?? ImageDimensions(width: image.size.width, height: image.size.height)
    }
    var words: [ReadingRegion] { stages[1]?.words ?? initial?.words ?? demo?.regions ?? [] }
    var lines: [ReadingRegion] { stages[1]?.lines ?? initial?.lines ?? demo?.lines ?? [] }
    var explanation: Reading? { Reading.bestExplanation(stages: stages, initial: initial) }
    var detailReady: Bool { stages[3] != nil || stages[4]?.consensusValidated == true }

    var photoText: String {
        if let text = (stages[1]?.text ?? initial?.text)?.trimmingCharacters(
            in: .whitespacesAndNewlines),
            !text.isEmpty
        {
            return text
        }
        let regions = lines.isEmpty ? words : lines
        return regions.map(\.text).joined(separator: lines.isEmpty ? " " : "\n")
    }

    func objects(in language: ReaderLanguage) -> [ReadingRegion] {
        let review = stages[4]?.consensusValidated == true ? stages[4] : nil
        let evidence = [review, stages[3], initial, stages[2]].compactMap { $0 }
        return evidence.lazy.map { $0.objectRegions(in: dimensions, language: language) }
            .first { !$0.isEmpty } ?? []
    }

    func text(inside area: ImageBox) -> String {
        func inside(_ regions: [ReadingRegion]) -> [String] {
            var seen = Set<String>()
            return regions.compactMap { region in
                guard let box = region.box, area.containsCenter(of: box) else { return nil }
                let text = region.text.trimmingCharacters(in: .whitespacesAndNewlines)
                return !text.isEmpty && seen.insert(text).inserted ? text : nil
            }
        }
        let visibleLines = inside(lines)
        return visibleLines.isEmpty
            ? inside(words).joined(separator: " ") : visibleLines.joined(separator: ". ")
    }

    func voice(for region: ReadingRegion, choice: SourceLanguage, fallback: ReaderLanguage) -> String {
        let line = lines.first { candidate in
            if let lineId = region.lineId, candidate.id == lineId { return true }
            guard let left = candidate.box, let right = region.box else { return false }
            return left.overlap(with: right) >= 0.65
        }
        let page = (lines.isEmpty ? words : lines).prefix(18).map(\.text).joined(separator: " ")
        let lineText = line?.text ?? ""
        let context = lineText.split(whereSeparator: \.isWhitespace).count >= 4 ? lineText : page
        return Voices.forPhoto(
            region.text, context: context, choice: choice, region: region.language ?? line?.language,
            capture: initial?.sourceLanguage, fallback: fallback)
    }
}

@MainActor
final class ReaderModel: ObservableObject {
    @Published private(set) var access: Enrollment?
    @Published private(set) var language: ReaderLanguage
    @Published var source: SourceLanguage = .automatic
    @Published var analysisMode: AnalysisMode = .instant {
        didSet {
            if oldValue != analysisMode, showingExplanation { stopActions() }
        }
    }
    @Published private(set) var gallery: [GalleryItem] = []
    @Published private(set) var reviewer = false
    @Published private(set) var document: ReaderDocument?
    @Published private(set) var busy = false
    @Published private(set) var galleryLoading = false
    @Published private(set) var enrolledBusy = false
    @Published private(set) var processing = false
    @Published private(set) var reviewing = false
    @Published private(set) var analysisClock: ReadingClock?
    @Published private(set) var playing = false
    @Published private(set) var explaining = false
    @Published private(set) var explanationUnavailable = false
    @Published private(set) var showingExplanation = false
    @Published private(set) var explanationPassages: [ExplanationPassage] = []
    @Published private(set) var explanationResultMode: AnalysisMode?
    @Published private(set) var explanationError: String?
    @Published private(set) var activeExplanationPassage: Int?
    @Published private(set) var explanationAudioUnavailable = false
    @Published private(set) var spokenPhotoLanguage: SourceLanguage?
    @Published private(set) var recording = false
    @Published private(set) var questionPending = false
    @Published private(set) var talkEnabled = false
    @Published private(set) var talkSupportsDeferredTarget = false
    @Published var error: String?
    @Published var text: String? {
        didSet { if textTranslation != nil { textTranslation = nil } }
    }
    @Published private(set) var textTranslation: String?
    @Published var focus: ImageBox?
    @Published var selectedStage = 1

    let api: VillageAPI
    let liveCameraAPI: VillageAPI
    let audio = AudioOutput()
    private let preferences: UserDefaults
    private let recorder = QuestionRecorder()
    private var selection = UUID()
    private var retries: (data: Data, id: String, imported: Bool, source: SourceLanguage)?
    private var readingTask: Task<Void, Never>?
    private var voiceTask: Task<Void, Never>?
    private var questionTask: Task<Void, Never>?
    private var explanationTask: Task<Void, Never>?
    private var voiceGeneration = UUID()
    private var questionGeneration = UUID()
    private var explanationGeneration = UUID()
    private var audioCache: [String: Data] = [:]
    private var translationCache: [String: String] = [:]
    private var photoAnalyses: [AnalysisMode: Reading] = [:]

    var canRetryCapture: Bool { retries != nil && !busy }

    init(
        preferences: UserDefaults = .standard, api: VillageAPI = VillageAPI(),
        enrollment: Enrollment? = EnrollmentStore.load()
    ) {
        self.preferences = preferences
        self.api = api
        liveCameraAPI = api.liveCameraClient()
        access = enrollment
        language = ReaderLanguage.preferred(for: enrollment?.tester, defaults: preferences)
    }

    func enroll(tester: String, code: String, invitation: String?) async {
        guard !enrolledBusy else { return }
        enrolledBusy = true
        defer { enrolledBusy = false }
        do {
            let value: Enrollment
            if let invitation, !invitation.isEmpty {
                value = try await api.enroll(invitation: invitation)
            } else {
                value = try await api.enroll(tester: tester, code: code)
            }
            try EnrollmentStore.save(value)
            language = ReaderLanguage.preferred(for: value.tester, defaults: preferences)
            access = value
        } catch { present(error) }
    }

    func signOut() {
        resetSelection()
        EnrollmentStore.clear()
        access = nil
        language = .english
        analysisMode = .instant
        gallery = []
        reviewer = false
        talkEnabled = false
        talkSupportsDeferredTarget = false
        audioCache = [:]
        translationCache = [:]
    }

    func refresh() async {
        guard let access else { return }
        async let loading: Void = refreshGallery()
        let config = try? await api.talkConfig(access)
        if self.access == access {
            talkSupportsDeferredTarget = config?.deferredTarget == true
            talkEnabled = config?.enabled == true
        }
        await loading
    }

    func refreshGallery() async {
        guard let access else { return }
        let language = self.language
        galleryLoading = true
        defer { if self.access == access && self.language == language { galleryLoading = false } }
        do {
            let response = try await api.gallery(access, language: language)
            guard self.access == access, self.language == language else { return }
            gallery = response.items
            reviewer = response.reviewMode
        } catch {
            if self.access == access, self.language == language { present(error) }
        }
    }

    func changeLanguage(_ language: ReaderLanguage) {
        guard self.language != language else { return }
        self.language = language
        if let tester = access?.tester { language.save(for: tester, defaults: preferences) }
        readingTask?.cancel()
        stopActions()
        dismissExplanation()
        photoAnalyses.removeAll()
        text = nil
        let previous = document
        selection = UUID()
        let ticket = selection
        processing = false
        reviewing = false
        analysisClock = nil
        selectedStage = 1
        document?.stages = previous?.stages.filter { $0.key == 1 } ?? [:]
        document?.conversation = []
        document?.failures = []
        let captureID = self.document?.id
        readingTask = Task {
            await refreshGallery()
            guard !Task.isCancelled, ticket == selection, let captureID else { return }
            if let refreshed = gallery.first(where: { $0.id == captureID }) {
                document?.stages = refreshed.stages
            }
            if document != nil, document?.demo == nil { await process(ticket) }
        }
    }

    func takePhoto(_ image: Data, imported: Bool) {
        resetSelection()
        retries = (
            image, UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(), imported,
            source
        )
        retryCapture()
    }

    func retryCapture() {
        guard !busy, let input = retries, let access else { return }
        let ticket = selection
        let language = self.language
        busy = true
        analysisClock = ReadingClock(startedAt: Date())
        readingTask = Task {
            defer { if ticket == selection { analysisClock?.finish(at: Date()) } }
            do {
                let image = try await Task.detached(priority: .userInitiated) {
                    try PhotoData.preview(input.data)
                }
                .value
                guard ticket == selection, !Task.isCancelled else { return }
                document = ReaderDocument(
                    id: input.id, label: language.label("New photo", "ಹೊಸ ಫೋಟೋ"),
                    image: image, initial: nil, demo: nil, retained: false, jpeg: nil, stages: [:])
                let jpeg = try await Task.detached(priority: .userInitiated) { try PhotoData.jpeg(image) }
                    .value
                guard ticket == selection, !Task.isCancelled else { return }
                document?.jpeg = jpeg
                let reading = try await api.capture(
                    jpeg, id: input.id, access: access, language: language,
                    source: input.source, imported: input.imported)
                guard ticket == selection, !Task.isCancelled else { return }
                guard let id = reading.captureId else { throw VillageError.invalidResponse }
                document = ReaderDocument(
                    id: id, label: reading.captureCode ?? "",
                    image: image, initial: reading, demo: nil,
                    retained: reading.retained == true, jpeg: jpeg, stages: [:])
                retries = nil
                busy = false
                await process(ticket)
                if !Task.isCancelled, ticket == selection, reading.retained == true {
                    await refreshGallery()
                }
            } catch {
                guard ticket == selection else { return }
                busy = false
                if document != nil { document?.failures.insert(1) }
                if case VillageError.invalidImage = error { retries = nil }
                present(error)
            }
        }
    }

    func open(_ item: GalleryItem) {
        guard let access else { return }
        resetSelection()
        let ticket = selection
        busy = true
        readingTask = Task {
            do {
                async let bytes = api.download(item.imageUrl, access: access)
                var demo: DemoReading?
                if item.kind == "demo", let url = item.resultUrl {
                    demo = try await api.decoder.decode(
                        DemoReading.self, from: api.download(url, access: access))
                }
                let data = try await bytes
                guard let image = UIImage(data: data) else { throw VillageError.invalidImage }
                guard ticket == selection, !Task.isCancelled else { return }
                let demoJPEG: Data?
                if demo != nil {
                    demoJPEG = try? await Task.detached(priority: .userInitiated) {
                        try PhotoData.jpeg(PhotoData.preview(data))
                    }.value
                } else {
                    demoJPEG = nil
                }
                guard ticket == selection, !Task.isCancelled else { return }
                document = ReaderDocument(
                    id: item.id, label: item.captureCode ?? item.label, image: image,
                    initial: item.result, demo: demo, retained: item.kind == "capture",
                    jpeg: demoJPEG, stages: item.stages)
                busy = false
                if item.kind == "capture" { await process(ticket) }
            } catch {
                guard ticket == selection else { return }
                busy = false
                present(error)
            }
        }
    }

    func retryReading() {
        guard !processing, !reviewing, document != nil else { return }
        let ticket = selection
        readingTask = Task { await process(ticket, retry: true) }
    }

    private func process(_ ticket: UUID, retry: Bool = false) async {
        guard let document, let access, document.demo == nil, !processing else { return }
        let missing = (1...3).filter { document.stages[$0] == nil }
        guard !missing.isEmpty else { return }
        let language = self.language
        processing = true
        if analysisClock == nil || retry { analysisClock = ReadingClock(startedAt: Date()) }
        if retry { self.document?.failures.subtract(missing) }
        defer {
            if ticket == selection {
                processing = false
                analysisClock?.finish(at: Date())
            }
        }
        let id = document.id
        let retained = document.retained
        let jpeg = document.jpeg
        let source = document.initial?.sourceLanguage
        let api = self.api
        await withTaskGroup(of: (Int, Result<Reading, Error>).self) { group in
            for stage in missing {
                group.addTask {
                    do {
                        let reading: Reading
                        if retained {
                            reading = try await api.stage(stage, id: id, access: access, language: language)
                        } else if let jpeg {
                            reading = try await api.unsavedStage(
                                stage, jpeg: jpeg, id: id, access: access,
                                language: language, source: source)
                        } else {
                            throw VillageError.unavailable
                        }
                        return (stage, .success(reading))
                    } catch { return (stage, .failure(error)) }
                }
            }
            for await (stage, result) in group {
                guard ticket == selection, !Task.isCancelled else {
                    group.cancelAll()
                    return
                }
                switch result {
                case .success(let evidence):
                    self.document?.stages[stage] = evidence
                    self.document?.failures.remove(stage)
                case .failure(let error):
                    self.document?.failures.insert(stage)
                    reportExpiry(error)
                }
            }
        }
    }

    func selectStage(_ stage: Int) {
        guard let document else { return }
        guard stage == 4, document.stages[4] == nil else {
            if stage == 1 || document.stages[stage] != nil { selectedStage = stage }
            return
        }
        guard document.retained, document.stages[3] != nil, !reviewing, let access else { return }
        let ticket = selection
        let language = self.language
        reviewing = true
        analysisClock = ReadingClock(startedAt: Date())
        self.document?.failures.remove(4)
        readingTask = Task {
            defer {
                if ticket == selection {
                    reviewing = false
                    analysisClock?.finish(at: Date())
                }
            }
            do {
                let review = try await api.stage(4, id: document.id, access: access, language: language)
                guard ticket == selection, !Task.isCancelled else { return }
                self.document?.stages[4] = review
                selectedStage = 4
            } catch {
                if ticket == selection, !Task.isCancelled {
                    self.document?.failures.insert(4)
                    present(error)
                }
            }
        }
    }

    func speak(_ text: String, suggested: String? = nil) {
        stopActions()
        self.text = text
        startVoice { try await self.readAloud(text, suggested: suggested) }
    }

    func requestExplanation(playWhenReady: Bool = true) {
        guard let document, let access, !explaining else { return }
        if playWhenReady, analysisMode != .instant {
            requestSelectedAnalysis(document, access: access)
            return
        }
        stopActions()
        explanationError = nil
        explanationResultMode = nil
        explanationUnavailable = false
        explanationAudioUnavailable = false
        showingExplanation = playWhenReady
        explanationPassages = []
        explaining = true
        focus = nil
        text = nil
        let ticket = selection
        let generation = explanationGeneration
        let language = self.language
        let pending = processing ? readingTask : nil
        explanationTask = Task {
            defer { if generation == explanationGeneration { explaining = false } }
            do {
                if self.document?.detailReady != true { await pending?.value }
                guard ticket == selection, generation == explanationGeneration, !Task.isCancelled else {
                    return
                }
                if self.document?.detailReady != true {
                    let detail: Reading
                    if document.retained {
                        detail = try await api.stage(3, id: document.id, access: access, language: language)
                    } else if let jpeg = document.jpeg {
                        detail = try await api.unsavedStage(
                            3, jpeg: jpeg, id: document.id, access: access, language: language,
                            source: document.initial?.sourceLanguage)
                    } else {
                        throw VillageError.unavailable
                    }
                    guard ticket == selection, generation == explanationGeneration, !Task.isCancelled else {
                        return
                    }
                    self.document?.stages[3] = detail
                    self.document?.failures.remove(3)
                }
            } catch {
                guard ticket == selection, generation == explanationGeneration, !Task.isCancelled else {
                    return
                }
                reportExpiry(error)
            }
            guard ticket == selection, generation == explanationGeneration, !Task.isCancelled else {
                return
            }
            if playWhenReady {
                explanationPassages = self.document?.explanation?.passages ?? []
                explanationUnavailable = explanationPassages.isEmpty
                if !explanationPassages.isEmpty {
                    explanationResultMode = .instant
                    playExplanation(from: 0)
                }
            } else {
                explanationUnavailable = self.document?.objects(in: language).isEmpty != false
            }
        }
    }

    private func requestSelectedAnalysis(_ document: ReaderDocument, access: Enrollment) {
        stopActions()
        showingExplanation = true
        explanationError = nil
        explanationUnavailable = false
        explaining = true
        focus = nil
        text = nil
        let ticket = selection
        let generation = explanationGeneration
        let mode = analysisMode
        let language = self.language
        explanationTask = Task {
            defer { if generation == explanationGeneration { explaining = false } }
            do {
                let reading: Reading
                if let cached = photoAnalyses[mode] {
                    reading = cached
                } else {
                    reading = try await api.analyzePhoto(
                        mode: mode, captureID: document.retained ? document.id : nil, jpeg: document.jpeg,
                        access: access, language: language)
                }
                guard ticket == selection, generation == explanationGeneration, !Task.isCancelled else { return }
                let passages = reading.passages
                guard !passages.isEmpty else { throw VillageError.invalidResponse }
                photoAnalyses[mode] = reading
                explanationPassages = passages
                explanationResultMode = mode
                playExplanation(from: 0)
            } catch {
                guard ticket == selection, generation == explanationGeneration, !Task.isCancelled else { return }
                reportExpiry(error)
                explanationError =
                    if case VillageError.analysisModeUnavailable = error {
                        language.label(
                            "This analysis mode isn’t available on this server yet.",
                            "ಈ ವಿಶ್ಲೇಷಣಾ ವಿಧಾನ ಸರ್ವರ್‌ನಲ್ಲಿ ಇನ್ನೂ ಲಭ್ಯವಿಲ್ಲ.")
                    } else {
                        language.label("Couldn’t prepare this explanation. Try again.", "ವಿವರಣೆ ಸಿದ್ಧವಾಗಲಿಲ್ಲ. ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ.")
                    }
            }
        }
    }

    func dismissExplanation() {
        showingExplanation = false
        explanationPassages = []
        explanationResultMode = nil
        explanationError = nil
        explanationUnavailable = false
        explanationAudioUnavailable = false
    }

    func playExplanation(from index: Int) {
        let passages = explanationPassages
        guard passages.indices.contains(index) else { return }
        stopActions()
        showingExplanation = true
        explanationAudioUnavailable = false
        let language = self.language
        startVoice {
            for next in index..<passages.count {
                try Task.checkCancellation()
                let passage = passages[next]
                self.activeExplanationPassage = next
                self.focus = passage.box
                do {
                    try await self.readAloud(passage.text, suggested: language.voice)
                } catch {
                    if Task.isCancelled { return }
                    self.reportExpiry(error)
                    self.explanationAudioUnavailable = true
                    break
                }
            }
            if !Task.isCancelled { self.activeExplanationPassage = nil }
        }
    }

    func readObject(_ region: ReadingRegion) {
        guard let document, let box = region.box else { return }
        stopActions()
        dismissExplanation()
        let visible = document.text(inside: box)
        let description = region.text
        let language = self.language
        focus = box
        text = [visible, description].filter { !$0.isEmpty }.joined(separator: "\n\n")
        startVoice {
            if !visible.isEmpty, visible.caseInsensitiveCompare(description) != .orderedSame {
                let source = ReadingRegion(text: visible, box: box, language: nil)
                let voice = document.voice(for: source, choice: self.source, fallback: language)
                do { try await self.readAloud(visible, suggested: voice) } catch {
                    try Task.checkCancellation()
                    self.reportExpiry(error)
                }
            }
            try await self.readAloud(description, suggested: language.voice)
        }
    }

    func readAll(words: Bool = false) {
        guard let document else { return }
        let lines = words || document.lines.isEmpty ? document.words : document.lines
        let verified = document.initial?.verifiedRegions ?? []
        var used = Set<Int>()
        var regions: [(line: ReadingRegion, verified: Bool)] = []
        for line in lines {
            if let box = line.box,
                let match = verified.firstIndex(where: { box.overlap(with: $0.box) >= 0.5 })
            {
                if used.insert(match).inserted {
                    regions.append((verified[match].reading(in: language), true))
                }
            } else {
                regions.append((line, false))
            }
        }
        for index in verified.indices where !used.contains(index) {
            regions.append((verified[index].reading(in: language), true))
        }
        guard !regions.isEmpty else { return }
        stopActions()
        dismissExplanation()
        startVoice {
            for (line, verified) in regions {
                try Task.checkCancellation()
                self.focus = line.box
                if let description = verified ? line.text : self.tifinaghMeaning(line) {
                    self.text = description
                    self.spokenPhotoLanguage = nil
                    try await self.readAloud(description, suggested: nil)
                } else {
                    try await self.readTextRegion(
                        line, in: document, meaning: !words, allowContext: false, speak: self.readAloud)
                }
            }
        }
    }

    func readRegion(_ region: ReadingRegion, meaning: Bool, allowContext: Bool = true) {
        stopActions()
        dismissExplanation()
        focus = region.box
        text = region.text
        if let box = region.box,
            let verified = document?.initial?.verifiedRegions?.first(where: {
                box.overlap(with: $0.box) >= 0.5
            })
        {
            speak(verified.reading(in: language).text)
            return
        }
        if let description = tifinaghMeaning(region) {
            speak(description)
            return
        }
        let document = self.document
        startVoice {
            try await self.readTextRegion(
                region, in: document, meaning: meaning, allowContext: allowContext, speak: self.readAloud)
        }
    }

    func readTextRegion(
        _ region: ReadingRegion, in document: ReaderDocument?, meaning: Bool, allowContext: Bool,
        speak: (String, String?) async throws -> Void
    ) async throws {
        let language = self.language
        let voice =
            document?.voice(for: region, choice: source, fallback: language)
            ?? Voices.forPhoto(
                region.text, context: "", choice: source, region: region.language, capture: nil,
                fallback: language)
        spokenPhotoLanguage = SourceLanguage(rawValue: voice)
        text = region.text
        try await speak(region.text, voice)
        try Task.checkCancellation()
        guard meaning, voice != language.voice, let access,
            region.text.unicodeScalars.contains(where: { $0.properties.isAlphabetic })
        else { return }
        let suggested = SourceLanguage(rawValue: voice)?.rawValue
        let values = [4, 3, 2].compactMap { document?.stages[$0] }.flatMap { $0.translations ?? [] }
        let known =
            values.first { $0.source?.caseInsensitiveCompare(region.text) == .orderedSame }?.translationKn
            ?? (allowContext ? context(for: region).first?.textKn : nil)
        let key = "\(language.rawValue)|\(suggested ?? "")|\(region.text)"
        let translation: String
        if let previous = known ?? translationCache[key], !previous.isEmpty {
            translation = previous
        } else {
            translation = try await api.translate(
                region.text, source: suggested, access: access, language: language)
            try Task.checkCancellation()
            if translationCache.count >= 100 { translationCache.removeAll(keepingCapacity: true) }
            translationCache[key] = translation
        }
        guard !translation.isEmpty, translation.caseInsensitiveCompare(region.text) != .orderedSame
        else { return }
        text = "\(region.text)\n\n\(translation)"
        textTranslation = translation
        try await speak(translation, language.voice)
    }

    private func context(for region: ReadingRegion) -> [SceneRegion] {
        let ids = Set([region.id, region.lineId].compactMap { $0 })
        return [4, 3, 2].compactMap { document?.stages[$0] }
            .flatMap { $0.transcriptionKn ?? [] }.filter { line in
                if !(line.lineIds ?? []).allSatisfy({ !ids.contains($0) }) { return true }
                guard let left = line.box, let right = region.box else { return false }
                return left.overlap(with: right) >= 0.55
            }
    }

    private func tifinaghMeaning(_ region: ReadingRegion) -> String? {
        let matching = context(for: region).compactMap(\.textKn)
        if let known = matching.first(where: {
            $0.range(
                of: #"^\s*(Tifinagh|Amazigh)\s+(text|script|line)\b"#,
                options: [.regularExpression, .caseInsensitive]) != nil
        }) {
            return known
        }
        guard region.text.unicodeScalars.contains(where: { (0x2d30...0x2d7f).contains($0.value) })
        else { return nil }
        return matching.first
            ?? language.label(
                "Hear the whole-image explanation for this Amazigh text.",
                "ಈ ಅಮಜಿಘ್ ಪಠ್ಯದ ಅರ್ಥಕ್ಕೆ ಚಿತ್ರದ ವಿವರಣೆಯನ್ನು ಕೇಳಿ.")
    }

    private func startVoice(_ operation: @escaping @MainActor () async throws -> Void) {
        let ticket = UUID()
        voiceGeneration = ticket
        playing = true
        voiceTask = Task {
            defer { if ticket == voiceGeneration { playing = false } }
            do { try await operation() } catch {
                if ticket == voiceGeneration, !Task.isCancelled { present(error) }
            }
        }
    }

    private func readAloud(_ text: String, suggested: String?) async throws {
        for chunk in Voices.chunks(text) {
            try Task.checkCancellation()
            let voice = Voices.language(for: chunk, suggested: suggested, fallback: language)
            if voice == "en-IN" || voice == "en-US" {
                try await audio.speak(chunk, voice: voice)
                continue
            }
            guard let access else { throw VillageError.expired }
            let key = "\(voice):\(chunk)"
            let data: Data
            if let cached = audioCache[key] {
                data = cached
            } else {
                do {
                    data = try await api.speech(chunk, voice: voice, access: access)
                } catch VillageError.expired {
                    throw VillageError.expired
                } catch {
                    try Task.checkCancellation()
                    try await audio.speak(chunk, voice: voice)
                    continue
                }
                if audioCache.count >= 40 { audioCache.removeAll(keepingCapacity: true) }
                audioCache[key] = data
            }
            try Task.checkCancellation()
            try await audio.play(data)
        }
    }

    func question() {
        if recording {
            finishQuestion()
            return
        }
        guard !questionPending, let document, document.retained || document.demo != nil else { return }
        stopActions()
        let ticket = selection
        let generation = questionGeneration
        questionPending = true
        questionTask = Task {
            do {
                try await recorder.start()
                guard ticket == selection, generation == questionGeneration, !Task.isCancelled else {
                    return
                }
                questionPending = false
                recording = true
                try await Task.sleep(for: .seconds(15))
                if ticket == selection, generation == questionGeneration, recording { finishQuestion() }
            } catch {
                if ticket == selection, generation == questionGeneration, !Task.isCancelled {
                    questionPending = false
                    present(error)
                }
            }
        }
    }

    private func finishQuestion() {
        guard recording, let document, let access else { return }
        questionTask?.cancel()
        recording = false
        questionPending = true
        let ticket = selection
        let generation = questionGeneration
        let focus = self.focus
        let language = self.language
        questionTask = Task {
            defer { if ticket == selection, generation == questionGeneration { questionPending = false } }
            do {
                let bytes = try recorder.finish()
                let answer = try await api.ask(
                    bytes, id: document.id, demo: document.demo != nil,
                    focus: focus, history: document.conversation, access: access,
                    language: language)
                guard ticket == selection, generation == questionGeneration, !Task.isCancelled else {
                    return
                }
                self.document?.conversation.append(
                    QuestionTurn(question: answer.question, answerKn: answer.answerKn))
                questionPending = false
                if let box = answer.evidence?.first?.box { self.focus = box }
                speak(answer.answerKn)
            } catch {
                if ticket == selection, generation == questionGeneration, !Task.isCancelled {
                    present(error)
                }
            }
        }
    }

    func stopActions() {
        voiceGeneration = UUID()
        questionGeneration = UUID()
        explanationGeneration = UUID()
        voiceTask?.cancel()
        questionTask?.cancel()
        explanationTask?.cancel()
        recorder.cancel()
        audio.stop()
        playing = false
        recording = false
        questionPending = false
        explaining = false
        activeExplanationPassage = nil
        spokenPhotoLanguage = nil
    }

    private func resetSelection() {
        selection = UUID()
        readingTask?.cancel()
        stopActions()
        dismissExplanation()
        photoAnalyses.removeAll()
        document = nil
        focus = nil
        text = nil
        busy = false
        retries = nil
        processing = false
        reviewing = false
        analysisClock = nil
        selectedStage = 1
    }

    private func reportExpiry(_ error: Error) {
        if case VillageError.expired = error { present(error) }
    }

    func present(_ error: Error) {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
        if case VillageError.expired = error { signOut() }
        self.error =
            (error as? VillageError)?.errorDescription
            ?? language.label(
                "Couldn’t complete this action. Try again.",
                "ಈ ಕೆಲಸವನ್ನು ಪೂರ್ಣಗೊಳಿಸಲಾಗಲಿಲ್ಲ. ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ.")
    }
}
