import SwiftUI
import Translation

struct TextTranslationRequest: Equatable, Identifiable {
    let id = UUID()
    let text: String
    let target: String
    var source: ReaderLanguage? = nil

    var nativeSource: ReaderLanguage? { source == .kannada ? .english : source }

    func cloudText(to target: ReaderLanguage, api: VillageAPI, access: Enrollment?) async throws -> String {
        guard let access else { throw VillageError.expired }
        return try await MessageTranslation.translate(text, target: target) { part in
            try await api.translate(part, source: nil, access: access, language: target)
        }
    }

    func nativeInput(api: VillageAPI, access: Enrollment?) async throws -> String {
        // Apple’s additional translation pairs can use the English rendering of a Kannada explanation.
        if source == .kannada { return try await cloudText(to: .english, api: api, access: access) }
        return text
    }
}

enum TextTranslationLanguages {
    static let standard = ["kn", "en"]

    static func name(_ code: String, in language: ReaderLanguage) -> String {
        if let readerLanguage = ReaderLanguage(rawValue: code) { return readerLanguage.name }
        return Locale(identifier: language.rawValue).localizedString(forIdentifier: code) ?? code
    }

    static func available(in language: ReaderLanguage) async -> [String] {
        guard #available(iOS 18, *) else { return standard }
        let languages = await LanguageAvailability().supportedLanguages
        let codes = Set(languages.map(\.minimalIdentifier)).subtracting(standard)
        return standard
            + codes.sorted {
                name($0, in: language).localizedCompare(name($1, in: language)) == .orderedAscending
            }
    }
}

enum TextTranslationIssue: Error {
    case expired, incomplete, unavailable, unsupportedPair

    init(_ error: Error) {
        switch error {
        case VillageError.expired: self = .expired
        case VillageError.translationIncomplete: self = .incomplete
        default: self = .unavailable
        }
    }

    func message(in language: ReaderLanguage) -> String {
        switch self {
        case .expired:
            language.label(
                "Open VillageLensAI and sign in to translate into this language.",
                "ಈ ಭಾಷೆಗೆ ಅನುವಾದಿಸಲು ವಿಲೇಜ್‌ಲೆನ್ಸ್ ತೆರೆಯಿರಿ ಮತ್ತು ಸೈನ್ ಇನ್ ಮಾಡಿ.")
        case .incomplete:
            language.label(
                "The translation was incomplete. Try a shorter passage.",
                "ಅನುವಾದ ಪೂರ್ಣಗೊಳ್ಳಲಿಲ್ಲ. ಚಿಕ್ಕ ಭಾಗವನ್ನು ಪ್ರಯತ್ನಿಸಿ.")
        case .unavailable:
            language.label("Couldn’t translate this text. Try again.", "ಈ ಪಠ್ಯವನ್ನು ಅನುವಾದಿಸಲಾಗಲಿಲ್ಲ. ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ.")
        case .unsupportedPair:
            language.label(
                "This language pair may be unavailable on your iPhone. Choose another language or try again.",
                "ಈ ಭಾಷೆಗಳ ಜೋಡಿ ನಿಮ್ಮ ಐಫೋನ್‌ನಲ್ಲಿ ಲಭ್ಯವಿಲ್ಲದಿರಬಹುದು. ಬೇರೆ ಭಾಷೆ ಆಯ್ಕೆಮಾಡಿ ಅಥವಾ ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ.")
        }
    }
}

struct TextTranslationTask: ViewModifier {
    let request: TextTranslationRequest?
    let api: VillageAPI
    let access: Enrollment?
    let finish: (TextTranslationRequest, Result<String, TextTranslationIssue>) -> Void

    func body(content: Content) -> some View {
        content
            .task(id: request) {
                guard let request, let target = ReaderLanguage(rawValue: request.target) else { return }
                do {
                    let output = try await request.cloudText(to: target, api: api, access: access)
                    complete(request, output: output)
                } catch {
                    fail(request, issue: TextTranslationIssue(error))
                }
            }
            .background {
                if #available(iOS 18, *), let request, ReaderLanguage(rawValue: request.target) == nil {
                    deviceTranslation(request)
                }
            }
    }

    @available(iOS 18, *)
    private func deviceTranslation(_ request: TextTranslationRequest) -> some View {
        Color.clear
            .frame(width: 0, height: 0)
            .translationTask(
                TranslationSession.Configuration(
                    source: request.nativeSource.map { Locale.Language(identifier: $0.rawValue) },
                    target: Locale.Language(identifier: request.target))
            ) { session in
                let input: String
                do {
                    input = try await request.nativeInput(api: api, access: access)
                    try Task.checkCancellation()
                } catch {
                    fail(request, issue: TextTranslationIssue(error))
                    return
                }
                do {
                    let result = try await session.translate(input)
                    complete(request, output: result.targetText)
                } catch {
                    fail(request, issue: .unsupportedPair)
                }
            }
            .id(request.id)
    }

    private func complete(_ request: TextTranslationRequest, output: String) {
        guard !Task.isCancelled else { return }
        if output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            finish(request, .failure(.unavailable))
        } else {
            finish(request, .success(output))
        }
    }

    private func fail(_ request: TextTranslationRequest, issue: TextTranslationIssue) {
        if !Task.isCancelled { finish(request, .failure(issue)) }
    }
}
