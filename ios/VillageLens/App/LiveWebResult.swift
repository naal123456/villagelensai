import Foundation

struct LiveWebLink: Identifiable, Equatable {
    let url: URL
    let title: String
    let host: String
    var id: URL { url }

    init?(url: String, title: String?) {
        guard url.utf8.count <= 4096,
            let components = URLComponents(string: url), components.scheme == "https",
            components.user == nil, components.password == nil,
            components.port == nil || components.port == 443,
            let host = components.host?.lowercased(),
            let suffix = host.split(separator: ".").last, suffix.contains(where: \.isLetter),
            host.contains("."), !host.hasSuffix("."),
            !["local", "localhost", "internal", "test", "invalid", "onion"].contains(suffix),
            let destination = components.url
        else { return nil }
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.url = destination
        self.title = trimmed.isEmpty ? host : String(trimmed.prefix(200))
        self.host = host
    }

    static func search(for query: String) -> Self? {
        guard let query = searchText(query) else { return nil }
        var url = URLComponents()
        url.scheme = "https"
        url.host = "www.google.com"
        url.path = "/search"
        url.queryItems = [URLQueryItem(name: "q", value: query)]
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let text = url.string else { return nil }
        return Self(url: text, title: query)
    }

    static func searchText(_ text: String) -> String? {
        guard !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        let normalized = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return normalized.isEmpty || normalized.count > 240 ? nil : normalized
    }
}

struct LiveGuideLink: Identifiable {
    enum Handoff: String, Decodable {
        case none, maps, transit, uber

        func label(_ language: ReaderLanguage) -> String {
            switch self {
            case .none: language.label("Open web search", "ವೆಬ್ ಹುಡುಕಾಟ ತೆರೆಯಿರಿ")
            case .maps: language.label("Open in Apple Maps", "Apple Maps‌ನಲ್ಲಿ ತೆರೆಯಿರಿ")
            case .transit: language.label("Transit directions", "ಸಾರ್ವಜನಿಕ ಸಾರಿಗೆ ಮಾರ್ಗ")
            case .uber: language.label("Check rides in Uber", "Uber‌ನಲ್ಲಿ ಸವಾರಿ ಪರಿಶೀಲಿಸಿ")
            }
        }
    }

    let search: LiveWebLink
    let handoff: Handoff
    let destination: URL?
    var id: URL { search.url }

    init?(query: String, handoff: Handoff = .none, place: String? = nil) {
        guard let search = LiveWebLink.search(for: query) else { return nil }
        self.search = search
        self.handoff = handoff
        switch handoff {
        case .none:
            destination = nil
        case .uber:
            destination = URL(string: "https://m.uber.com/looking")
        case .maps, .transit:
            guard let place = place.flatMap(LiveWebLink.searchText) else {
                destination = nil
                return
            }
            var url = URLComponents()
            url.scheme = "https"
            url.host = "maps.apple.com"
            if #available(iOS 18.4, *) {
                url.path = handoff == .transit ? "/directions" : "/search"
                url.queryItems =
                    handoff == .transit
                    ? [URLQueryItem(name: "destination", value: place), URLQueryItem(name: "mode", value: "transit")]
                    : [URLQueryItem(name: "query", value: place)]
            } else {
                url.queryItems =
                    handoff == .transit
                    ? [URLQueryItem(name: "daddr", value: place), URLQueryItem(name: "dirflg", value: "r")]
                    : [URLQueryItem(name: "q", value: place)]
            }
            url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            destination = url.url
        }
    }
}

struct LiveWebResult: Identifiable {
    let id: String
    let text: AttributedString
    let links: [LiveWebLink]

    init?(event: LiveCameraEvent) {
        guard event.type == "response.event", event.event?.type == "response.output_item.done",
            let item = event.event?.item, item.type == "message", item.role == "assistant",
            let id = item.id, let parts = item.content
        else { return nil }
        var text = AttributedString()
        var links: [LiveWebLink] = []
        for part in parts {
            guard part.type == "output_text", let raw = part.text, !raw.isEmpty else { continue }
            var paragraph = AttributedString(raw)
            for annotation in part.annotations ?? [] {
                guard annotation.type == "url_citation", let url = annotation.url,
                    let link = LiveWebLink(url: url, title: annotation.title)
                else { continue }
                if !links.contains(where: { $0.id == link.id }) { links.append(link) }
                if let start = annotation.startIndex, let end = annotation.endIndex, start >= 0, end > start,
                    let first = raw.unicodeScalars.index(raw.startIndex, offsetBy: start, limitedBy: raw.endIndex),
                    let last = raw.unicodeScalars.index(raw.startIndex, offsetBy: end, limitedBy: raw.endIndex),
                    let lower = AttributedString.Index(first, within: paragraph),
                    let upper = AttributedString.Index(last, within: paragraph)
                {
                    paragraph[lower..<upper].link = link.url
                }
            }
            if !text.characters.isEmpty { text += AttributedString("\n\n") }
            text += paragraph
        }
        guard !links.isEmpty else { return nil }
        self.id = id
        self.text = text
        self.links = links
    }
}
