import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ResultTextFile: FileDocument {
    static let readableContentTypes: [UTType] = [.plainText]
    let text: String

    init(_ text: String) { self.text = text }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents,
            let text = String(data: bytes, encoding: .utf8)
        else { throw CocoaError(.fileReadCorruptFile) }
        self.text = text
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

struct ResultExport: View {
    struct TranslationOptions {
        let languages: [String]
        let isBusy: Bool
        let select: (String) -> Void
    }

    let text: String
    let filename: String
    let language: ReaderLanguage
    var translation: TranslationOptions? = nil
    @State private var savedFile: ResultTextFile?
    @State private var saving = false
    @State private var saveFailed = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack { actions }
            if translation != nil {
                VStack(alignment: .leading) {
                    HStack { shareAndSave }
                    HStack { copyAndTranslate }
                }
            }
            VStack(alignment: .leading) { actions }
        }
        .buttonStyle(.bordered)
        .fileExporter(
            isPresented: $saving, document: savedFile, contentType: .plainText, defaultFilename: filename
        ) { result in
            savedFile = nil
            if case .failure(let error) = result, (error as NSError).code != NSUserCancelledError {
                saveFailed = true
            }
        }
        .alert(
            language.label("Couldn’t save the text file", "ಪಠ್ಯ ಕಡತವನ್ನು ಉಳಿಸಲಾಗಲಿಲ್ಲ"),
            isPresented: $saveFailed
        ) {
            Button(language.label("OK", "ಸರಿ"), role: .cancel) {}
        }
    }

    @ViewBuilder private var actions: some View {
        shareAndSave
        copyAndTranslate
    }

    @ViewBuilder private var shareAndSave: some View {
        ShareLink(item: text, subject: Text(filename)) {
            Label(language.label("Share", "ಹಂಚಿಕೊಳ್ಳಿ"), systemImage: "square.and.arrow.up")
        }
        Button(language.label("Save to Files", "ಕಡತಗಳಲ್ಲಿ ಉಳಿಸಿ"), systemImage: "arrow.down.to.line") {
            savedFile = ResultTextFile(text)
            saving = true
        }
    }

    @ViewBuilder private var copyAndTranslate: some View {
        Button(language.label("Copy", "ನಕಲಿಸಿ"), systemImage: "doc.on.doc") {
            UIPasteboard.general.string = text
        }
        if let translation {
            Menu {
                ForEach(translation.languages, id: \.self) { code in
                    Button(TextTranslationLanguages.name(code, in: language)) { translation.select(code) }
                }
            } label: {
                Label(language.label("Translate", "ಅನುವಾದಿಸಿ"), systemImage: "character.bubble")
            }
            .disabled(translation.isBusy)
        }
    }
}

struct TranslatableResultActions: View {
    let text: String
    let source: ReaderLanguage
    let filename: String
    let language: ReaderLanguage
    let api: VillageAPI
    let access: Enrollment?
    @State private var available = TextTranslationLanguages.standard
    @State private var request: TextTranslationRequest?
    @State private var translation: (text: String, target: String)?
    @State private var issue: TextTranslationIssue?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ResultExport(
                text: text, filename: filename, language: language,
                translation: .init(languages: available.filter { $0 != source.rawValue }, isBusy: request != nil) {
                    target in
                    guard request == nil, translation?.target != target else { return }
                    issue = nil
                    request = TextTranslationRequest(text: text, target: target, source: source)
                })
            if request != nil {
                ProgressView(language.label("Translating…", "ಅನುವಾದಿಸಲಾಗುತ್ತಿದೆ…"))
            }
            if let issue { Text(issue.message(in: language)).foregroundStyle(.secondary) }
            if let translation {
                Text(TextTranslationLanguages.name(translation.target, in: language))
                    .font(.subheadline.weight(.semibold))
                Text(translation.text).textSelection(.enabled)
                ResultExport(text: translation.text, filename: "VillageLens-translation", language: language)
            }
        }
        .task { available = await TextTranslationLanguages.available(in: language) }
        .modifier(TextTranslationTask(request: request, api: api, access: access, finish: finishTranslation))
        .onChange(of: text) { _, _ in clearTranslation() }
        .onChange(of: source) { _, _ in clearTranslation() }
    }

    private func finishTranslation(
        _ completed: TextTranslationRequest, outcome: Result<String, TextTranslationIssue>
    ) {
        guard completed == request else { return }
        switch outcome {
        case .success(let text): translation = (text, completed.target)
        case .failure(let issue): self.issue = issue
        }
        request = nil
    }

    private func clearTranslation() {
        request = nil
        translation = nil
        issue = nil
    }
}
