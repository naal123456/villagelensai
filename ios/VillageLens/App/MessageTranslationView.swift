import SwiftUI

struct MessageTranslationView: View {
    private let api: VillageAPI
    private let access: Enrollment?
    private let language: ReaderLanguage
    private let finish: () -> Void
    @State private var photos: [SharedPhoto]
    private let showsTextEditor: Bool
    private let translatesOnOpen: Bool
    @State private var text: String
    @State private var target: String
    @State private var available = TextTranslationLanguages.standard
    @State private var request: TextTranslationRequest?
    @State private var output: String?
    @State private var failure: String?
    @State private var mayOfferPhotoAnalysis: Bool
    @State private var beganSharedTranslation = false
    @State private var analysisMode: AnalysisMode = .instant
    @FocusState private var editing: Bool

    init(
        text: String = "", target: ReaderLanguage = .kannada, api: VillageAPI, access: Enrollment?,
        language: ReaderLanguage, photos: [SharedPhoto] = [],
        translatesOnOpen: Bool = false, finish: @escaping () -> Void
    ) {
        _text = State(initialValue: text)
        _target = State(initialValue: target.rawValue)
        self.api = api
        self.access = access
        self.language = language
        self.finish = finish
        _photos = State(initialValue: photos)
        let hasSharedText = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        self.showsTextEditor = photos.isEmpty || hasSharedText
        self.translatesOnOpen = translatesOnOpen && hasSharedText
        _mayOfferPhotoAnalysis = State(initialValue: !translatesOnOpen || !hasSharedText)
    }

    var body: some View {
        NavigationStack {
            Form {
                if showsTextEditor { textSections }
                if mayOfferPhotoAnalysis, !photos.isEmpty {
                    AnalysisModePicker(language: language, selection: $analysisMode)
                    if photos.count > 1 {
                        PhotoGroupAnalysisView(
                            photos: photos, api: api, access: access, language: language,
                            outputLanguage: ReaderLanguage(rawValue: target) ?? .kannada, mode: analysisMode
                        ) { _ in EmptyView() }
                    }
                    ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                        SharedPhotoAnalysisView(
                            photo: photo, api: api, access: access, language: language,
                            outputLanguage: ReaderLanguage(rawValue: target) ?? .kannada, analysisMode: analysisMode,
                            number: photos.count > 1 ? index + 1 : nil,
                            onSkip: { photos.removeAll { $0.id == photo.id } })
                    }
                }
            }
            .navigationTitle(
                showsTextEditor
                    ? (photos.isEmpty
                        ? language.label("Translate Text", "ಪಠ್ಯ ಅನುವಾದ") : language.label("Shared items", "ಹಂಚಿದ ವಿಷಯ"))
                    : language.label("Shared photo", "ಹಂಚಿದ ಫೋಟೋ")
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(language.label("Done", "ಮುಗಿಯಿತು"), action: finish)
                }
            }
            .task {
                if translatesOnOpen, !beganSharedTranslation {
                    beganSharedTranslation = true
                    beginTranslation()
                }
                available = await TextTranslationLanguages.available(in: language)
            }
            .modifier(TextTranslationTask(request: request, api: api, access: access, finish: finishTranslation))
            .onChange(of: text) { _, _ in clearResult() }
            .onChange(of: target) { _, _ in clearResult() }
        }
    }

    @ViewBuilder private var textSections: some View {
        Section {
            TextEditor(text: $text)
                .frame(minHeight: 90, maxHeight: 200)
                .accessibilityLabel(language.label("Original text", "ಮೂಲ ಪಠ್ಯ"))
                .focused($editing)
            HStack {
                PasteButton(payloadType: String.self) { values in
                    text = MessageTranslation.joinMessages([text] + values)
                }
                .accessibilityLabel(language.label("Paste text", "ಪಠ್ಯ ಅಂಟಿಸಿ"))
                .accessibilityHint(
                    language.label("Adds copied messages to the end", "ನಕಲಿಸಿದ ಸಂದೇಶಗಳನ್ನು ಕೊನೆಯಲ್ಲಿ ಸೇರಿಸುತ್ತದೆ"))
                Spacer()
                if !trimmedText.isEmpty {
                    Button(language.label("Clear text", "ಪಠ್ಯ ತೆರವುಗೊಳಿಸಿ")) { text = "" }
                        .buttonStyle(.borderless)
                }
            }
        } header: {
            Text(language.label("Original text", "ಮೂಲ ಪಠ್ಯ"))
        }
        .disabled(request != nil)

        Section {
            Picker(language.label("Translate to", "ಅನುವಾದದ ಭಾಷೆ"), selection: $target) {
                ForEach(available, id: \.self) { code in
                    Text(TextTranslationLanguages.name(code, in: language)).tag(code)
                }
            }
            .disabled(request != nil)
            Button(language.label("Translate", "ಅನುವಾದಿಸಿ"), systemImage: "character.bubble") {
                beginTranslation()
            }
            .disabled(trimmedText.isEmpty || request != nil)
            if request != nil {
                ProgressView(language.label("Translating…", "ಅನುವಾದಿಸಲಾಗುತ್ತಿದೆ…"))
            }
            if let failure { Text(failure).foregroundStyle(.secondary) }
        }

        if let output {
            Section {
                Text(output).textSelection(.enabled)
                ResultExport(text: output, filename: "VillageLens-translation", language: language)
            } header: {
                Text(TextTranslationLanguages.name(target, in: language))
            }
        }
    }

    private func beginTranslation() {
        guard request == nil, !trimmedText.isEmpty else { return }
        editing = false
        failure = nil
        output = nil
        request = TextTranslationRequest(text: trimmedText, target: target)
    }

    private var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func clearResult() {
        output = nil
        failure = nil
    }

    private func finishTranslation(
        _ completed: TextTranslationRequest, outcome: Result<String, TextTranslationIssue>
    ) {
        guard completed == request else { return }
        switch outcome {
        case .success(let text): output = text
        case .failure(let issue): failure = issue.message(in: language)
        }
        request = nil
        mayOfferPhotoAnalysis = true
    }
}
