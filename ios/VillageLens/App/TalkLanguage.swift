import Foundation

enum TalkLanguage: String, CaseIterable, Codable, Identifiable {
    case automatic = "auto"
    case english = "en"
    case spanish = "es"
    case portuguese = "pt"
    case darija = "ary"
    case french = "fr"
    case kannada = "kn"
    case hindi = "hi"
    var id: String { rawValue }
    var voice: String {
        switch self {
        case .automatic, .english: "en-IN"
        case .spanish: "es-ES"
        case .portuguese: "pt-PT"
        case .darija: "ar-SA"
        case .french: "fr-FR"
        case .kannada: "kn-IN"
        case .hindi: "hi-IN"
        }
    }
    var title: String {
        switch self {
        case .automatic: "Auto"
        case .english: "English"
        case .spanish: "Español"
        case .portuguese: "Português"
        case .darija: "الدارجة"
        case .french: "Français"
        case .kannada: "ಕನ್ನಡ"
        case .hindi: "हिन्दी"
        }
    }
}
