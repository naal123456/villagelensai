import SwiftUI

struct InlineTranslation {
    private(set) var text = ""
    private(set) var target = ReaderLanguage.kannada.rawValue
    private(set) var request: TextTranslationRequest?
    private(set) var output: String?
    private(set) var failure: TextTranslationIssue?

    init(text: String = "", target: String = ReaderLanguage.kannada.rawValue) {
        self.text = text
        self.target = target
    }

    var canTranslate: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    mutating func edit(_ text: String) {
        self.text = text
        clearResult()
    }

    mutating func paste(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        self.text = MessageTranslation.joinMessages([self.text, text])
        translate()
    }

    mutating func select(_ target: String) {
        guard target != self.target else { return }
        self.target = target
        translate()
    }

    mutating func translate() {
        clearResult()
        guard canTranslate else { return }
        request = TextTranslationRequest(text: text.trimmingCharacters(in: .whitespacesAndNewlines), target: target)
    }

    mutating func finish(_ completed: TextTranslationRequest, outcome: Result<String, TextTranslationIssue>) {
        guard request == completed else { return }
        request = nil
        switch outcome {
        case .success(let result): output = result
        case .failure(let issue): failure = issue
        }
    }

    private mutating func clearResult() {
        request = nil
        output = nil
        failure = nil
    }
}

struct HomeInputView<PhotoContent: View>: View {
    let mode: AnalysisMode
    let api: VillageAPI
    let access: Enrollment
    let language: ReaderLanguage
    let automaticShare: Int?
    @Binding var lastImportedShare: Int
    @Binding var photos: [SharedPhoto]
    let canChoosePhoto: Bool
    let choosePhoto: () -> Void
    let openPhoto: (SharedPhoto) async throws -> Void
    @ViewBuilder let photoContent: () -> PhotoContent
    @State private var translation = InlineTranslation()
    @State private var showTextField = false
    @State private var pasteRequest: PasteRequest?
    @State private var pasteError: String?

    private enum PasteRequest: Equatable {
        case manual(UUID)
        case shared(Int)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if canChoosePhoto, photos.isEmpty, !translation.canTranslate {
                    Button(language.label("Choose photo", "ಫೋಟೋ ಆಯ್ಕೆಮಾಡಿ"), systemImage: "photo", action: choosePhoto)
                }
                Spacer(minLength: 0)
                Button(language.label("Paste", "ಅಂಟಿಸಿ"), systemImage: "doc.on.clipboard") {
                    pasteRequest = .manual(UUID())
                }
                .disabled(pasteRequest != nil)
                .accessibilityLabel(language.label("Paste text or photo", "ಪಠ್ಯ ಅಥವಾ ಫೋಟೋ ಅಂಟಿಸಿ"))
                Button {
                    showTextField.toggle()
                } label: {
                    Image(systemName: "keyboard").frame(minWidth: 30, minHeight: 30)
                }
                .accessibilityLabel(language.label("Type text", "ಪಠ್ಯ ಟೈಪ್ ಮಾಡಿ"))
            }
            .buttonStyle(.bordered)
            if let pasteError {
                Text(pasteError).font(.subheadline).foregroundStyle(.secondary)
            }
            if pasteRequest != nil {
                ProgressView(language.label("Opening items…", "ವಿಷಯ ತೆರೆಯುತ್ತಿದೆ…"))
            }
            if showTextField || translation.canTranslate {
                InlineTranslationFields(
                    translation: $translation, api: api, access: access, language: language,
                    focusOnAppear: showTextField && !translation.canTranslate)
            }
            if !photos.isEmpty {
                HStack {
                    Text(language.label("Imported photos", "ಆಮದು ಮಾಡಿದ ಫೋಟೋಗಳು")).font(.subheadline.weight(.semibold))
                    Spacer()
                    Button(language.label("Clear photos", "ಫೋಟೋಗಳನ್ನು ತೆರವುಗೊಳಿಸಿ")) { photos = [] }
                }
                if photos.count > 1 {
                    PhotoGroupAnalysisView(
                        photos: photos, api: api, access: access, language: language, outputLanguage: language,
                        mode: mode
                    ) { draft in
                        PhotoQuestionMicrophone(text: draft, language: language)
                    }
                }
                ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                    VStack(alignment: .leading, spacing: 8) {
                        SharedPhotoAnalysisView(
                            photo: photo, api: api, access: access, language: language, outputLanguage: language,
                            analysisMode: mode, number: photos.count > 1 ? index + 1 : nil, openInReader: openPhoto,
                            onSkip: { photos.removeAll { $0.id == photo.id } })
                    }
                }
            }
            photoContent()
        }
        .task(id: pasteRequest) {
            guard let request = pasteRequest else { return }
            await receive(request)
        }
        .onChange(of: automaticShare, initial: true) { _, change in
            guard let change, change != lastImportedShare else { return }
            pasteRequest = .shared(change)
        }
    }

    private func receive(_ request: PasteRequest) async {
        pasteError = nil
        let board = UIPasteboard.general
        let items: IncomingItems?
        let share: Int?
        switch request {
        case .shared(let change):
            share = change
            items = change == lastImportedShare ? nil : IncomingItems.shared(from: board, change: change)
        case .manual:
            share = ShareClipboard.pendingChange(on: board, after: -1)
            items = share == lastImportedShare ? nil : await IncomingItems.paste(from: board)
        }
        guard !Task.isCancelled, pasteRequest == request else { return }
        pasteRequest = nil
        if let share, share == lastImportedShare { return }
        guard let items, !items.isEmpty else {
            pasteError =
                if case .shared = request {
                    language.label("Tap Paste to load shared items.", "ಹಂಚಿದ ವಿಷಯ ತೆರೆಯಲು ಅಂಟಿಸಿ ಒತ್ತಿ.")
                } else {
                    language.label("Couldn’t paste text or a photo.", "ಪಠ್ಯ ಅಥವಾ ಫೋಟೋ ಅಂಟಿಸಲಾಗಲಿಲ್ಲ.")
                }
            return
        }
        if let share { lastImportedShare = share }
        translation.paste(items.text)
        photos.append(contentsOf: items.photos)
    }
}

struct PhotoTextTranslation: View {
    let text: String
    let api: VillageAPI
    let access: Enrollment
    let language: ReaderLanguage
    @State private var translation = InlineTranslation()
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(
            language.label("Translate photo text", "ಫೋಟೋದ ಪಠ್ಯ ಅನುವಾದಿಸಿ"), isExpanded: $expanded
        ) {
            InlineTranslationFields(translation: $translation, api: api, access: access, language: language)
        }
        .onChange(of: expanded) { _, isExpanded in
            guard isExpanded, translation.text.isEmpty else { return }
            translation = InlineTranslation(text: text, target: language.rawValue)
        }
        .onChange(of: text) { _, value in if expanded { translation.edit(value) } }
        .onChange(of: language) { _, value in
            if expanded { translation = InlineTranslation(text: text, target: value.rawValue) }
        }
    }
}

private struct InlineTranslationFields: View {
    @Binding var translation: InlineTranslation
    let api: VillageAPI
    let access: Enrollment
    let language: ReaderLanguage
    var focusOnAppear = false
    @State private var available = TextTranslationLanguages.standard
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(
                language.label("Paste or type text", "ಪಠ್ಯ ಅಂಟಿಸಿ ಅಥವಾ ಟೈಪ್ ಮಾಡಿ"),
                text: Binding(get: { translation.text }, set: { translation.edit($0) }), axis: .vertical
            )
            .lineLimit(1...3)
            .textFieldStyle(.roundedBorder)
            .focused($editing)
            .onAppear { if focusOnAppear { editing = true } }
            if translation.canTranslate {
                HStack {
                    Picker(
                        language.label("Translate to", "ಅನುವಾದದ ಭಾಷೆ"),
                        selection: Binding(
                            get: { translation.target },
                            set: {
                                editing = false
                                translation.select($0)
                            })
                    ) {
                        ForEach(available, id: \.self) { code in
                            Text(TextTranslationLanguages.name(code, in: language)).tag(code)
                        }
                    }
                    .pickerStyle(.menu)
                    Spacer()
                    if translation.request == nil, translation.output == nil {
                        Button(language.label("Translate", "ಅನುವಾದಿಸಿ")) {
                            editing = false
                            translation.translate()
                        }
                        .buttonStyle(.bordered)
                    }
                    Button {
                        translation.edit("")
                    } label: {
                        Image(systemName: "xmark.circle").frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel(language.label("Clear text", "ಪಠ್ಯ ತೆರವುಗೊಳಿಸಿ"))
                }
                if translation.request != nil {
                    ProgressView(language.label("Translating…", "ಅನುವಾದಿಸಲಾಗುತ್ತಿದೆ…"))
                }
                if let failure = translation.failure { Text(failure.message(in: language)).foregroundStyle(.secondary) }
                if let output = translation.output {
                    Text(output).textSelection(.enabled)
                    ResultExport(text: output, filename: "VillageLens-translation", language: language)
                }
            }
        }
        .task(id: language) { available = await TextTranslationLanguages.available(in: language) }
        .onChange(of: translation.request?.id) { _, value in if value != nil { editing = false } }
        .modifier(
            TextTranslationTask(request: translation.request, api: api, access: access) { completed, outcome in
                translation.finish(completed, outcome: outcome)
            })
    }
}
