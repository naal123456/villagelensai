import XCTest

@testable import VillageLens

final class MessageTranslationTests: XCTestCase {
    func testPasteKeepsEveryMessageInOrderAndAddsLaterCopiesToTheDraft() {
        let initial = MessageTranslation.joinMessages(["", "First message", "\n  ", "Second\nmessage"])
        XCTAssertEqual(initial, "First message\n\nSecond\nmessage")
        XCTAssertEqual(
            MessageTranslation.joinMessages([initial, "Third message"]),
            "First message\n\nSecond\nmessage\n\nThird message")
    }

    func testKannadaTargetKeepsExistingKannadaAndLineBreaks() async throws {
        var requests: [String] = []
        let translated = try await MessageTranslation.translate(
            "Hello\r\nನಮಸ್ಕಾರ! Are we ready?\n123 👍", target: .kannada
        ) { part in
            requests.append(part)
            return part == "Hello" ? "ಹಲೋ" : "ನಾವು ಸಿದ್ಧವೇ?"
        }

        XCTAssertEqual(requests, ["Hello", "Are we ready?"])
        XCTAssertEqual(translated, "ಹಲೋ\r\nನಮಸ್ಕಾರ! ನಾವು ಸಿದ್ಧವೇ?\n123 👍")
    }

    func testEnglishTargetSendsKannadaToTheTranslator() async throws {
        let translated = try await MessageTranslation.translate("ನಮಸ್ಕಾರ", target: .english) { part in
            XCTAssertEqual(part, "ನಮಸ್ಕಾರ")
            return "Hello"
        }

        XCTAssertEqual(translated, "Hello")
    }

    func testLongMessageStaysWithinTheEndpointLimit() {
        let text = String(repeating: "Bonjour café 😀 ", count: 100) + String(repeating: "a", count: 600)
        let parts = MessageTranslation.parts(text, target: .kannada)

        XCTAssertEqual(parts.map(\.text).joined(), text)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertTrue(parts.allSatisfy { $0.text.unicodeScalars.count <= 180 })
    }

    func testAnIncompletePassageIsRetriedInSmallerPiecesWithoutRepeatingEarlierLines() async throws {
        let passage = String(repeating: "word ", count: 30).trimmingCharacters(in: .whitespaces)
        let original = "Header\n\n\(passage)"
        var attempts: [String] = []
        let translated = try await MessageTranslation.translate(original, target: .kannada) { part in
            attempts.append(part)
            if part.count >= 100 { throw VillageError.translationIncomplete }
            return part.replacingOccurrences(of: "Header", with: "ಶೀರ್ಷಿಕೆ").replacingOccurrences(of: "word", with: "ಪದ")
        }

        XCTAssertEqual(attempts.prefix(2), ["Header", passage])
        XCTAssertEqual(attempts.count, 4)
        XCTAssertEqual(translated, "ಶೀರ್ಷಿಕೆ\n\n\(passage.replacingOccurrences(of: "word", with: "ಪದ"))")
    }

    func testOlderServerFailureIsRecognizedForPassageRetry() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [IncompleteTranslationProtocol.self]
        let api = VillageAPI(configuration: configuration)
        let access = Enrollment(tester: "a3", cookie: "test-session", expiry: .distantFuture)

        do {
            _ = try await api.translate("A synthetic message", source: nil, access: access, language: .kannada)
            XCTFail("Expected an incomplete translation error")
        } catch VillageError.translationIncomplete {}
    }

    func testKannadaPhotoExplanationCanBeTranslatedAsText() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ExplanationTextTranslationProtocol.self]
        let api = VillageAPI(configuration: configuration)
        let access = Enrollment(tester: "a3", cookie: "test-session", expiry: .distantFuture)
        let request = TextTranslationRequest(text: "ಎಲೆಯಲ್ಲಿ ಹಾನಿ ಕಾಣುತ್ತದೆ.", target: "en", source: .kannada)

        let translation = try await request.cloudText(to: .english, api: api, access: access)
        XCTAssertEqual(translation, "Damage is visible on the leaf.")
        XCTAssertEqual(request.text, "ಎಲೆಯಲ್ಲಿ ಹಾನಿ ಕಾಣುತ್ತದೆ.")
    }

    func testAdditionalLanguageUsesEnglishInputForAKannadaExplanation() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ExplanationTextTranslationProtocol.self]
        let api = VillageAPI(configuration: configuration)
        let access = Enrollment(tester: "a3", cookie: "test-session", expiry: .distantFuture)
        let request = TextTranslationRequest(text: "ಎಲೆಯಲ್ಲಿ ಹಾನಿ ಕಾಣುತ್ತದೆ.", target: "fr", source: .kannada)
        let existingEnglish = TextTranslationRequest(text: "Visible damage.", target: "fr", source: .english)

        let englishInput = try await request.nativeInput(api: api, access: access)
        let directInput = try await existingEnglish.nativeInput(api: api, access: nil)
        XCTAssertEqual(englishInput, "Damage is visible on the leaf.")
        XCTAssertEqual(request.nativeSource, .english)
        XCTAssertEqual(directInput, existingEnglish.text)
    }
}

private final class ExplanationTextTranslationProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        XCTAssertEqual(url.path, "/api/translate")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-VillageLens-Output-Language"), "en")
        let body = #"{"translation_kn":"Damage is visible on the leaf."}"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class IncompleteTranslationProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.path == "/api/translate" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
            let response = HTTPURLResponse(url: url, statusCode: 500, httpVersion: nil, headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
