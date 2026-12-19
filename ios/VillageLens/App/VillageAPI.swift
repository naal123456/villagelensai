import Foundation
import Security

final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

final class VillageAPI {
    static let accessCookie = "villagelens_access_v2"
    static let maximumPhotoGroupBytes = 15 * 1024 * 1024
    let origin: URL
    private let session: URLSession
    let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    init(origin: URL? = nil, configuration: URLSessionConfiguration = .ephemeral) {
        let configured = Bundle.main.object(forInfoDictionaryKey: "VillageLensServerOrigin") as? String
        self.origin = origin ?? configured.flatMap(URL.init(string:)) ?? URL(string: "https://villagelensai.com")!
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 120
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    func liveCameraClient(
        pilotOrigin: String? = Bundle.main.object(forInfoDictionaryKey: "VillageLensLiveCameraOrigin") as? String
    ) -> VillageAPI {
        guard let pilotOrigin, let parts = URLComponents(string: pilotOrigin),
            parts.scheme == "https", parts.host != nil, parts.user == nil, parts.password == nil,
            parts.query == nil, parts.fragment == nil, parts.path.isEmpty || parts.path == "/",
            let url = parts.url
        else { return self }
        return VillageAPI(origin: url)
    }

    func endpoint(_ path: String, query: [URLQueryItem] = [], socket: Bool = false) throws -> URL {
        guard path.hasPrefix("/"), !path.hasPrefix("//"), !path.contains("\\"),
            !path.contains("?"), !path.contains("#"),
            var parts = URLComponents(url: origin, resolvingAgainstBaseURL: false),
            parts.scheme == "https", parts.host != nil, parts.user == nil, parts.password == nil
        else { throw VillageError.invalidResponse }
        parts.path = path
        parts.queryItems = query.isEmpty ? nil : query
        parts.fragment = nil
        if socket { parts.scheme = "wss" }
        guard let url = parts.url else { throw VillageError.invalidResponse }
        return url
    }

    private func request(
        _ path: String, method: String = "GET", enrollment: Enrollment? = nil,
        language: ReaderLanguage = .kannada, query: [URLQueryItem] = [],
        socket: Bool = false
    ) throws -> URLRequest {
        var request = URLRequest(
            url: try endpoint(path, query: query, socket: socket),
            cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        if let enrollment {
            guard enrollment.expiry > Date() else { throw VillageError.expired }
            request.setValue("\(Self.accessCookie)=\(enrollment.cookie)", forHTTPHeaderField: "Cookie")
            request.setValue(enrollment.tester, forHTTPHeaderField: "X-VillageLens-Tester-ID")
            request.setValue(language.rawValue, forHTTPHeaderField: "X-VillageLens-Output-Language")
        }
        return request
    }

    private func execute(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw VillageError.invalidResponse }
        return (data, response)
    }

    private func data(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await execute(request)
        if response.statusCode == 401 { throw VillageError.expired }
        guard (200...299).contains(response.statusCode) else { throw VillageError.unavailable }
        return data
    }

    private func decode<T: Decodable>(_ request: URLRequest, as type: T.Type) async throws -> T {
        try decoder.decode(type, from: await data(request))
    }

    func enroll(tester: String, code: String) async throws -> Enrollment {
        guard Enrollment.testers.contains(tester), !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw VillageError.enrollment }
        return try await enroll(
            path: "/access", tester: tester, fields: ["tester": tester, "code": code],
            status: 303)
    }

    func enroll(invitation: String) async throws -> Enrollment {
        guard let token = Enrollment.invitation(from: invitation, origin: origin),
            let tester = token.split(separator: ".").first
        else { throw VillageError.enrollment }
        return try await enroll(
            path: "/access/link", tester: String(tester), fields: ["token": token],
            status: 200)
    }

    private func enroll(path: String, tester: String, fields: [String: String], status: Int) async throws -> Enrollment
    {
        var form = URLComponents()
        form.queryItems = fields.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = try request(path, method: "POST")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let (_, response) = try await execute(request)
        guard response.statusCode == status,
            let header = response.value(forHTTPHeaderField: "Set-Cookie"),
            let match = header.range(
                of: #"villagelens_access_v2=\d+\.[0-9a-f]{64}(?=;|,|$)"#,
                options: .regularExpression)
        else { throw VillageError.enrollment }
        let value = String(header[match].dropFirst(Self.accessCookie.count + 1))
        guard let timestamp = value.split(separator: ".").first.flatMap({ Double($0) }) else {
            throw VillageError.enrollment
        }
        let expiry = Date(timeIntervalSince1970: timestamp + 30 * 24 * 60 * 60)
        guard expiry > Date() else { throw VillageError.enrollment }
        return Enrollment(tester: tester, cookie: value, expiry: expiry)
    }

    func gallery(_ access: Enrollment, language: ReaderLanguage) async throws -> GalleryResponse {
        try await decode(request("/api/gallery", enrollment: access, language: language), as: GalleryResponse.self)
    }

    func download(_ path: String, access: Enrollment) async throws -> Data {
        guard path.hasPrefix("/api/captures/") || path.hasPrefix("/a/demo/") else { throw VillageError.invalidResponse }
        return try await data(request(path, enrollment: access))
    }

    func capture(
        _ jpeg: Data, id: String, access: Enrollment, language: ReaderLanguage,
        source: SourceLanguage, imported: Bool
    ) async throws -> Reading {
        var request = try request("/api/capture", method: "POST", enrollment: access, language: language)
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.setValue(id, forHTTPHeaderField: "X-VillageLens-Capture-ID")
        request.setValue(source.rawValue, forHTTPHeaderField: "X-VillageLens-Source-Language")
        request.setValue(
            imported ? "photo-library-v1" : "file-camera", forHTTPHeaderField: "X-VillageLens-Capture-Source")
        request.httpBody = jpeg
        return try await decode(request, as: Reading.self)
    }

    func stage(_ number: Int, id: String, access: Enrollment, language: ReaderLanguage) async throws -> Reading {
        try await decode(
            request(
                "/api/captures/\(id)/process/\(number)", method: "POST", enrollment: access,
                language: language), as: StageReading.self
        ).result
    }

    func unsavedStage(
        _ number: Int, jpeg: Data, id: String? = nil, access: Enrollment,
        language: ReaderLanguage, source: String?
    ) async throws -> Reading {
        var request = try request("/api/read/\(number)", method: "POST", enrollment: access, language: language)
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.setValue(id, forHTTPHeaderField: "X-VillageLens-Capture-ID")
        request.setValue(source, forHTTPHeaderField: "X-VillageLens-Source-Language")
        request.httpBody = jpeg
        return try await decode(request, as: Reading.self)
    }

    func analyzePhoto(
        mode: AnalysisMode, captureID: String?, jpeg: Data?, access: Enrollment, language: ReaderLanguage
    ) async throws -> Reading {
        let path =
            captureID.map { "/api/captures/\($0)/analysis/\(mode.rawValue)" }
            ?? "/api/read/analysis/\(mode.rawValue)"
        var request = try request(path, method: "POST", enrollment: access, language: language)
        if captureID == nil {
            guard let jpeg else { throw VillageError.invalidImage }
            request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
            request.httpBody = jpeg
        }
        return try await photoAnalysis(request, as: Reading.self, missing: .analysisModeUnavailable)
    }

    func askAboutUnsavedPhoto(
        _ jpeg: Data, question: String, access: Enrollment, language: ReaderLanguage, mode: AnalysisMode = .instant
    ) async throws -> Answer {
        let path = mode == .instant ? "/api/read/ask" : "/api/read/analysis/\(mode.rawValue)/ask"
        let request = try photoQuestionRequest(
            path, images: [jpeg], question: question, access: access, language: language)
        return try await photoAnalysis(
            request, as: Answer.self, missing: mode == .instant ? .photoQuestionUnavailable : .analysisModeUnavailable)
    }

    func analyzePhotoGroup(
        _ images: [Data], question: String, access: Enrollment, language: ReaderLanguage, mode: AnalysisMode
    ) async throws -> Answer {
        let request = try photoQuestionRequest(
            "/api/read/group/\(mode.rawValue)", images: images, question: question, access: access, language: language)
        guard (request.httpBody?.count ?? 0) <= Self.maximumPhotoGroupBytes else {
            throw VillageError.photoGroupTooLarge
        }
        let answer = try await photoAnalysis(request, as: Answer.self, missing: .photoGroupUnavailable)
        guard answer.photoCount == images.count, answer.analysisMode == mode.rawValue else {
            throw VillageError.invalidResponse
        }
        return answer
    }

    private func photoQuestionRequest(
        _ path: String, images: [Data], question: String, access: Enrollment, language: ReaderLanguage
    ) throws -> URLRequest {
        var request = try request(path, method: "POST", enrollment: access, language: language)
        let boundary = UUID().uuidString
        var body = Data(
            "--\(boundary)\r\nContent-Disposition: form-data; name=\"question\"\r\n\r\n\(question)\r\n".utf8)
        for (number, jpeg) in images.enumerated() {
            body.append(
                contentsOf: ("--\(boundary)\r\n"
                    + "Content-Disposition: form-data; name=\"image\"; filename=\"photo-\(number + 1).jpg\"\r\n"
                    + "Content-Type: image/jpeg\r\n\r\n").utf8)
            body.append(jpeg)
            body.append(contentsOf: "\r\n".utf8)
        }
        body.append(contentsOf: "--\(boundary)--\r\n".utf8)
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }

    private func photoAnalysis<T: Decodable>(
        _ request: URLRequest, as type: T.Type, missing: VillageError
    ) async throws -> T {
        let (bytes, response) = try await execute(request)
        if response.statusCode == 401 { throw VillageError.expired }
        if response.statusCode == 413, case .photoGroupUnavailable = missing { throw VillageError.photoGroupTooLarge }
        if response.statusCode == 404 {
            let payload = try? JSONDecoder().decode([String: String].self, from: bytes)
            throw payload?["error"] == "CAPTURE_NOT_FOUND" ? VillageError.invalidImage : missing
        }
        guard (200...299).contains(response.statusCode) else { throw VillageError.unavailable }
        return try decoder.decode(type, from: bytes)
    }

    func speech(_ text: String, voice: String, access: Enrollment) async throws -> Data {
        try await data(
            jsonRequest(
                "/api/speech", access: access, language: .kannada,
                fields: ["text": text, "language": voice]))
    }

    func translate(
        _ text: String, source: String?, access: Enrollment,
        language: ReaderLanguage
    ) async throws -> String {
        var fields = ["text": text]
        fields["source_language"] = source
        let request = try jsonRequest("/api/translate", access: access, language: language, fields: fields)
        let (bytes, response) = try await execute(request)
        if response.statusCode == 401 { throw VillageError.expired }
        // Older deployments return 500 if a partial translation cannot be decoded.
        if response.statusCode == 500
            || (response.statusCode == 503
                && (try? decoder.decode([String: String].self, from: bytes))?["error"]
                    == "OPENAI_TRANSLATION_INCOMPLETE")
        {
            throw VillageError.translationIncomplete
        }
        guard (200...299).contains(response.statusCode) else { throw VillageError.unavailable }
        return try decoder.decode(Translation.self, from: bytes).translationKn
    }

    private func jsonRequest(
        _ path: String, access: Enrollment, language: ReaderLanguage,
        fields: [String: String]
    ) throws -> URLRequest {
        var request = try request(path, method: "POST", enrollment: access, language: language)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(fields)
        return request
    }

    func ask(
        _ audio: Data, id: String, demo: Bool, focus: ImageBox?, history: [QuestionTurn],
        access: Enrollment, language: ReaderLanguage
    ) async throws -> Answer {
        let base = demo ? "/api/demos" : "/api/captures"
        var request = try request("\(base)/\(id)/ask-audio", method: "POST", enrollment: access, language: language)
        let boundary = UUID().uuidString
        var body = Data()
        func append(_ string: String) { body.append(contentsOf: string.utf8) }
        func field(_ name: String, _ value: Data) {
            append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
            body.append(value)
            append("\r\n")
        }
        append(
            "--\(boundary)\r\nContent-Disposition: form-data; name=\"audio\"; filename=\"question.m4a\"\r\nContent-Type: audio/mp4\r\n\r\n"
        )
        body.append(audio)
        append("\r\n")
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        field("history", try encoder.encode(Array(history.suffix(6))))
        if let focus { field("focus_box", try encoder.encode(focus)) }
        append("--\(boundary)--\r\n")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return try await decode(request, as: Answer.self)
    }

    func talkConfig(_ access: Enrollment) async throws -> TalkConfig {
        try await decode(
            request(
                "/api/talk/config", enrollment: access,
                query: [URLQueryItem(name: "tester", value: access.tester)]),
            as: TalkConfig.self
        )
    }

    func liveCameraConfig(_ access: Enrollment) async throws -> LiveCameraConfig {
        var request = try request("/api/live-camera/config", enrollment: access)
        request.timeoutInterval = 10
        return try await decode(request, as: LiveCameraConfig.self)
    }

    func startLiveCamera(
        _ sdp: String, access: Enrollment, language: ReaderLanguage, mode: AnalysisMode? = nil
    ) async throws -> String {
        let query = mode.map { [URLQueryItem(name: "mode", value: $0.rawValue)] } ?? []
        var request = try request(
            "/api/live-camera/session", method: "POST", enrollment: access, language: language, query: query)
        request.timeoutInterval = 22
        request.setValue("application/sdp", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(sdp.utf8)
        return try await decode(request, as: LiveCameraAnswer.self).sdp
    }

    func talkSocket(
        _ access: Enrollment, translateTo language: TalkLanguage, deferTarget: Bool = false
    ) throws -> URLSessionWebSocketTask {
        // Older servers use the automatic route with the listener's language.
        let query = [
            URLQueryItem(name: "tester", value: access.tester),
            URLQueryItem(name: "my_language", value: language.rawValue),
            URLQueryItem(name: "other_language", value: "auto"),
            deferTarget
                ? URLQueryItem(name: "defer_target", value: "1")
                : URLQueryItem(name: "translate_to", value: language.rawValue),
        ]
        var request = try request("/api/talk/turn", enrollment: access, query: query, socket: true)
        let parts = URLComponents(url: origin, resolvingAgainstBaseURL: false)
        let host = parts?.host ?? ""
        let authority = parts?.port.map { "\(host):\($0)" } ?? host
        request.setValue("https://\(authority)", forHTTPHeaderField: "Origin")
        return session.webSocketTask(with: request)
    }
}

enum EnrollmentStore {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "org.villagelens.reader",
        kSecAttrAccount as String: "tester-session",
    ]

    static func load() -> Enrollment? {
        var attributes = query
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(attributes as CFDictionary, &result) == errSecSuccess,
            let data = result as? Data, let access = try? JSONDecoder().decode(Enrollment.self, from: data),
            Enrollment.testers.contains(access.tester), access.expiry > Date()
        else { return nil }
        return access
    }

    static func save(_ access: Enrollment) throws {
        let data = try JSONEncoder().encode(access)
        let value = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            var attributes = query
            attributes[kSecValueData as String] = data
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess else { throw VillageError.unavailable }
        } else if status != errSecSuccess {
            throw VillageError.unavailable
        }
    }

    static func clear() {
        SecItemDelete(query as CFDictionary)
    }
}
