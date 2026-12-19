import SwiftUI

struct AnalysisModePicker: View {
    let language: ReaderLanguage
    @Binding var selection: AnalysisMode
    var options = AnalysisMode.allCases

    var body: some View {
        Picker(language.label("Analysis mode", "ವಿಶ್ಲೇಷಣಾ ವಿಧಾನ"), selection: $selection) {
            ForEach(options) { mode in Text(mode.title(language)).tag(mode) }
        }
        .pickerStyle(.menu)
        .frame(minHeight: 44)
    }
}

struct SharedPhoto: Identifiable {
    static let maximumGroupCount = 100
    let id = UUID()
    let load: (Int) async throws -> Data

    func preview() async throws -> Data { try await load(320) }

    func analyze(
        _ question: String, api: VillageAPI, access: Enrollment, language: ReaderLanguage, mode: AnalysisMode = .instant
    ) async throws -> String {
        let jpeg = try await load(1600)
        try Task.checkCancellation()
        if question.isEmpty {
            let reading =
                if mode == .instant {
                    try await api.unsavedStage(3, jpeg: jpeg, access: access, language: language, source: nil)
                } else {
                    try await api.analyzePhoto(
                        mode: mode, captureID: nil, jpeg: jpeg, access: access, language: language)
                }
            return Self.resultText(reading.passages.map(\.text) + [reading.uncertaintyKn, reading.warningKn])
        }
        let answer = try await api.askAboutUnsavedPhoto(
            jpeg, question: question, access: access, language: language, mode: mode)
        return Self.resultText([answer.answerKn, answer.uncertaintyKn, answer.warningKn])
    }

    static func analyzeTogether(
        _ photos: [SharedPhoto], question: String, api: VillageAPI, access: Enrollment,
        language: ReaderLanguage, mode: AnalysisMode
    ) async throws -> String {
        guard (2...maximumGroupCount).contains(photos.count) else { throw VillageError.photoGroupTooLarge }
        let size = photos.count > 15 ? 1024 : 1600
        var images: [Data] = []
        var bytes = 0
        for photo in photos {
            try Task.checkCancellation()
            let image = try await photo.load(size)
            bytes += image.count
            guard bytes < VillageAPI.maximumPhotoGroupBytes else { throw VillageError.photoGroupTooLarge }
            images.append(image)
        }
        try Task.checkCancellation()
        let answer = try await api.analyzePhotoGroup(
            images, question: question, access: access, language: language, mode: mode)
        return resultText([answer.answerKn, answer.uncertaintyKn, answer.warningKn])
    }

    private static func resultText(_ values: [String?]) -> String {
        var seen = Set<String>()
        let sections = values.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        return MessageTranslation.joinMessages(sections)
    }
}

enum PhotoGroupQuestion {
    static let maximumLength = 500

    static func followUp(_ question: String, previousAnswer: String?) -> String {
        guard !question.isEmpty, let previousAnswer, !previousAnswer.isEmpty else { return question }
        let prefix = "Follow-up: \(question)\nPrevious answer for context: "
        let remaining = maximumLength - prefix.unicodeScalars.count
        guard remaining >= 30 else { return question }
        return prefix + String(previousAnswer.unicodeScalars.prefix(remaining))
    }
}

struct PhotoGroupAnalysisView<Microphone: View>: View {
    let photos: [SharedPhoto]
    let api: VillageAPI
    let access: Enrollment?
    let language: ReaderLanguage
    let outputLanguage: ReaderLanguage
    let mode: AnalysisMode
    @ViewBuilder let microphone: (Binding<String>) -> Microphone
    @State private var question = ""
    @State private var request: Request?
    @State private var result: (text: String, language: ReaderLanguage, mode: AnalysisMode)?
    @State private var error: String?
    @FocusState private var editing: Bool

    private struct Request: Identifiable {
        let id = UUID()
        let photos: [SharedPhoto]
        let question: String
        let previousAnswer: String?
        let language: ReaderLanguage
        let mode: AnalysisMode
    }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(
                    result == nil
                        ? language.label("Ask about these photos", "ಈ ಫೋಟೋಗಳ ಬಗ್ಗೆ ಕೇಳಿ")
                        : language.label("Ask a follow-up about these photos", "ಈ ಫೋಟೋಗಳ ಬಗ್ಗೆ ಮತ್ತೊಂದು ಪ್ರಶ್ನೆ ಕೇಳಿ")
                )
                .font(.subheadline.weight(.semibold))
                HStack(alignment: .bottom, spacing: 6) {
                    TextField(
                        result == nil
                            ? language.label("Type a question (optional)", "ಪ್ರಶ್ನೆ ಟೈಪ್ ಮಾಡಿ (ಐಚ್ಛಿಕ)")
                            : language.label("Type your follow-up", "ನಿಮ್ಮ ಮುಂದಿನ ಪ್ರಶ್ನೆಯನ್ನು ಟೈಪ್ ಮಾಡಿ"),
                        text: $question, axis: .vertical
                    )
                    .lineLimit(2...4)
                    .padding(10)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 9))
                    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.secondary.opacity(0.5)) }
                    .focused($editing)
                    if request == nil { microphone($question).id(photos.map(\.id)) }
                }
                Button(
                    result != nil && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? language.label("Ask follow-up", "ಮುಂದಿನ ಪ್ರಶ್ನೆ ಕೇಳಿ")
                        : language.label("Analyze together (\(photos.count))", "ಒಟ್ಟಿಗೆ ವಿಶ್ಲೇಷಿಸಿ (\(photos.count))"),
                    systemImage: result == nil ? "photo.on.rectangle.angled" : "bubble.left"
                ) {
                    editing = false
                    error = nil
                    request = Request(
                        photos: photos, question: question.trimmingCharacters(in: .whitespacesAndNewlines),
                        previousAnswer: result?.text,
                        language: outputLanguage, mode: mode)
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    request != nil || question.unicodeScalars.count > PhotoGroupQuestion.maximumLength
                        || photos.count > SharedPhoto.maximumGroupCount)
                if photos.count > SharedPhoto.maximumGroupCount {
                    Text(language.label("Choose up to 100 photos.", "100 ಫೋಟೋಗಳವರೆಗೆ ಆಯ್ಕೆಮಾಡಿ."))
                } else if question.unicodeScalars.count > PhotoGroupQuestion.maximumLength {
                    Text(language.label("Use 500 characters or fewer.", "500 ಅಕ್ಷರ ಅಥವಾ ಕಡಿಮೆ ಬಳಸಿ."))
                }
                if request != nil {
                    ProgressView(language.label("Analyzing photos together…", "ಫೋಟೋಗಳನ್ನು ಒಟ್ಟಿಗೆ ವಿಶ್ಲೇಷಿಸಲಾಗುತ್ತಿದೆ…"))
                }
                if let error { Text(error).foregroundStyle(.secondary) }
                if let result {
                    Text(result.mode.title(language)).font(.caption).foregroundStyle(.secondary)
                    Text(result.text).textSelection(.enabled)
                    TranslatableResultActions(
                        text: result.text, source: result.language, filename: "VillageLens-photo-group",
                        language: language, api: api, access: access)
                }
            }
        }
        .onChange(of: photos.map(\.id)) { _, _ in
            request = nil
            result = nil
            error = nil
            question = ""
        }
        .task(id: request?.id) {
            guard let request else { return }
            await analyze(request)
        }
    }

    private func analyze(_ current: Request) async {
        defer { if request?.id == current.id { request = nil } }
        do {
            guard let access else { throw VillageError.expired }
            let answer = try await SharedPhoto.analyzeTogether(
                current.photos,
                question: PhotoGroupQuestion.followUp(current.question, previousAnswer: current.previousAnswer),
                api: api, access: access,
                language: current.language, mode: current.mode)
            guard !Task.isCancelled, request?.id == current.id else { return }
            guard !answer.isEmpty else { throw VillageError.invalidResponse }
            result = (answer, current.language, current.mode)
            if question.trimmingCharacters(in: .whitespacesAndNewlines) == current.question { question = "" }
        } catch {
            guard !Task.isCancelled, request?.id == current.id else { return }
            self.error =
                switch error {
                case VillageError.photoGroupTooLarge:
                    language.label(
                        "These photos are too large to send together. Choose fewer photos.",
                        "ಈ ಫೋಟೋಗಳನ್ನು ಒಟ್ಟಿಗೆ ಕಳುಹಿಸಲಾಗಲಿಲ್ಲ. ಕಡಿಮೆ ಫೋಟೋಗಳನ್ನು ಆಯ್ಕೆಮಾಡಿ.")
                case VillageError.photoGroupUnavailable:
                    language.label(
                        "Analyzing several photos together isn’t available on this server yet.",
                        "ಈ ಸರ್ವರ್‌ನಲ್ಲಿ ಹಲವು ಫೋಟೋಗಳನ್ನು ಒಟ್ಟಿಗೆ ವಿಶ್ಲೇಷಿಸುವುದು ಇನ್ನೂ ಲಭ್ಯವಿಲ್ಲ.")
                case VillageError.expired:
                    language.label("Sign in to analyze photos.", "ಫೋಟೋ ವಿಶ್ಲೇಷಿಸಲು ಸೈನ್ ಇನ್ ಮಾಡಿ.")
                default:
                    language.label(
                        "Couldn’t analyze the photos together. Try again.",
                        "ಫೋಟೋಗಳನ್ನು ಒಟ್ಟಿಗೆ ವಿಶ್ಲೇಷಿಸಲಾಗಲಿಲ್ಲ. ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ.")
                }
        }
    }
}

struct SharedPhotoAnalysisView: View {
    private struct Request: Equatable {
        let id = UUID()
        let question: String
        let language: ReaderLanguage
        let mode: AnalysisMode
    }

    let photo: SharedPhoto
    let api: VillageAPI
    let access: Enrollment?
    let language: ReaderLanguage
    let outputLanguage: ReaderLanguage
    let analysisMode: AnalysisMode
    let number: Int?
    var openInReader: ((SharedPhoto) async throws -> Void)?
    var onSkip: (() -> Void)?
    @State private var thumbnail: UIImage?
    @State private var previewUnavailable = false
    @State private var question = ""
    @State private var request: Request?
    @State private var result: (text: String, language: ReaderLanguage, mode: AnalysisMode)?
    @State private var error: String?
    @State private var skipped = false
    @State private var openingInReader = false
    @FocusState private var editingQuestion: Bool

    var body: some View {
        if !skipped {
            Section {
                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable().scaledToFit()
                        .frame(maxHeight: 210)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(language.label("Shared photo", "ಹಂಚಿದ ಫೋಟೋ"))
                } else if previewUnavailable {
                    Text(language.label("Preview unavailable", "ಪೂರ್ವವೀಕ್ಷಣೆ ಲಭ್ಯವಿಲ್ಲ"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                TextField(
                    language.label("Question about the photo (optional)", "ಫೋಟೋ ಬಗ್ಗೆ ಪ್ರಶ್ನೆ (ಐಚ್ಛಿಕ)"),
                    text: $question, axis: .vertical
                )
                .lineLimit(1...3)
                .focused($editingQuestion)
                .disabled(request != nil)
                if question.unicodeScalars.count > 500 {
                    Text(language.label("Use 500 characters or fewer.", "500 ಅಕ್ಷರ ಅಥವಾ ಕಡಿಮೆ ಬಳಸಿ."))
                        .foregroundStyle(.secondary)
                }
                Button(language.label("Analyze photo", "ಫೋಟೋ ವಿಶ್ಲೇಷಿಸಿ"), systemImage: "viewfinder") {
                    editingQuestion = false
                    error = nil
                    request = Request(
                        question: question.trimmingCharacters(in: .whitespacesAndNewlines),
                        language: outputLanguage, mode: analysisMode)
                }
                .disabled(request != nil || question.unicodeScalars.count > 500)
                if request != nil { ProgressView(language.label("Analyzing photo…", "ಫೋಟೋ ವಿಶ್ಲೇಷಿಸಲಾಗುತ್ತಿದೆ…")) }
                if let error { Text(error).foregroundStyle(.secondary) }
                if let result {
                    Text("\(result.language.name) · \(result.mode.title(language))")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(result.text).textSelection(.enabled)
                    TranslatableResultActions(
                        text: result.text, source: result.language, filename: "VillageLens-photo-analysis",
                        language: language, api: api, access: access)
                }
                if openInReader != nil {
                    Button(language.label("Open in reader", "ಓದುವ ಸಾಧನದಲ್ಲಿ ತೆರೆಯಿರಿ"), systemImage: "doc.viewfinder") {
                        openingInReader = true
                    }
                    .disabled(request != nil)
                }
                Button(language.label("Skip photo", "ಫೋಟೋ ಬಿಟ್ಟುಬಿಡಿ")) {
                    if let onSkip { onSkip() } else { skipped = true }
                }
                .disabled(request != nil)
            } header: {
                if let number {
                    Text(language.label("Analyze photo \(number)?", "ಫೋಟೋ \(number) ವಿಶ್ಲೇಷಿಸಬೇಕೇ?"))
                } else {
                    Text(language.label("Analyze this photo?", "ಈ ಫೋಟೋ ವಿಶ್ಲೇಷಿಸಬೇಕೇ?"))
                }
            }
            .disabled(openingInReader)
            .task(id: openingInReader) {
                guard openingInReader, let openInReader else { return }
                defer { openingInReader = false }
                do {
                    try await openInReader(photo)
                } catch {
                    if !Task.isCancelled {
                        self.error = language.label(
                            "This shared photo couldn’t be opened.", "ಈ ಹಂಚಿದ ಫೋಟೋ ತೆರೆಯಲಾಗಲಿಲ್ಲ.")
                    }
                }
            }
            .task(id: request) {
                guard let request else { return }
                await analyze(request)
            }
            .task { await loadPreview() }
        }
    }

    private func loadPreview() async {
        guard thumbnail == nil, !previewUnavailable else { return }
        do {
            let data = try await photo.preview()
            guard !Task.isCancelled else { return }
            thumbnail = UIImage(data: data)
            previewUnavailable = thumbnail == nil
        } catch {
            if !Task.isCancelled { previewUnavailable = true }
        }
    }

    private func analyze(_ current: Request) async {
        defer { if current == request { request = nil } }
        do {
            guard let access else { throw VillageError.expired }
            let analysis = try await photo.analyze(
                current.question, api: api, access: access, language: current.language, mode: current.mode)
            guard !Task.isCancelled, current == request else { return }
            guard !analysis.isEmpty else { throw VillageError.invalidResponse }
            result = (analysis, current.language, current.mode)
        } catch {
            guard !Task.isCancelled, current == request else { return }
            switch error {
            case VillageError.expired:
                self.error = language.label(
                    "Open VillageLensAI and sign in to analyze photos.", "ಫೋಟೋ ವಿಶ್ಲೇಷಿಸಲು ವಿಲೇಜ್‌ಲೆನ್ಸ್ ತೆರೆಯಿರಿ ಮತ್ತು ಸೈನ್ ಇನ್ ಮಾಡಿ.")
            case VillageError.photoQuestionUnavailable:
                self.error = language.label(
                    "Photo questions aren’t enabled on this server yet. Clear the question for a general explanation.",
                    "ಈ ಸರ್ವರ್‌ನಲ್ಲಿ ಫೋಟೋ ಪ್ರಶ್ನೆಗಳು ಇನ್ನೂ ಲಭ್ಯವಿಲ್ಲ. ಸಾಮಾನ್ಯ ವಿವರಣೆಗೆ ಪ್ರಶ್ನೆಯನ್ನು ತೆರವುಗೊಳಿಸಿ.")
            case VillageError.analysisModeUnavailable:
                self.error = language.label(
                    "This analysis mode isn’t available on this server yet.",
                    "ಈ ವಿಶ್ಲೇಷಣಾ ವಿಧಾನ ಸರ್ವರ್‌ನಲ್ಲಿ ಇನ್ನೂ ಲಭ್ಯವಿಲ್ಲ.")
            case VillageError.unavailable:
                self.error = language.label(
                    "The photo analysis service is unavailable right now.",
                    "ಫೋಟೋ ವಿಶ್ಲೇಷಣಾ ಸೇವೆ ಈಗ ಲಭ್ಯವಿಲ್ಲ.")
            case VillageError.invalidImage:
                self.error = language.label(
                    "This shared photo couldn’t be opened.", "ಈ ಹಂಚಿದ ಫೋಟೋ ತೆರೆಯಲಾಗಲಿಲ್ಲ.")
            default:
                self.error = language.label("Couldn’t analyze this photo. Try again.", "ಈ ಫೋಟೋ ವಿಶ್ಲೇಷಿಸಲಾಗಲಿಲ್ಲ. ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ.")
            }
        }
    }
}
