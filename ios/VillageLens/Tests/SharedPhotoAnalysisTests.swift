import XCTest

@testable import VillageLens

final class SharedPhotoAnalysisTests: XCTestCase {
    func testGroupFollowUpKeepsItsQuestionAndBoundedPreviousContext() {
        let question = "What else can you tell me about it?"
        let answer = String(repeating: "ಹಿಂದಿನ ಉತ್ತರ. ", count: 100)
        let followUp = PhotoGroupQuestion.followUp(question, previousAnswer: answer)
        XCTAssertTrue(followUp.hasPrefix("Follow-up: " + question))
        XCTAssertTrue(followUp.contains("ಹಿಂದಿನ ಉತ್ತರ"))
        XCTAssertEqual(followUp.unicodeScalars.count, PhotoGroupQuestion.maximumLength)
        XCTAssertEqual(PhotoGroupQuestion.followUp(question, previousAnswer: nil), question)
        let longest = String(repeating: "a", count: 500)
        XCTAssertEqual(PhotoGroupQuestion.followUp(longest, previousAnswer: answer), longest)
    }

    private let access = Enrollment(tester: "a3", cookie: "test-session", expiry: .distantFuture)

    private func api(host: String = "example.invalid") -> VillageAPI {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SharedPhotoProtocol.self]
        return VillageAPI(origin: URL(string: "https://\(host)")!, configuration: configuration)
    }

    func testShareExtensionSupportsTextAlongsideLargerPhotoSelections() throws {
        let plugins = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let share = try XCTUnwrap(Bundle(url: plugins.appendingPathComponent("VillageLensShare.appex")))
        let configuration = try XCTUnwrap(share.infoDictionary?["NSExtension"] as? [String: Any])
        let attributes = try XCTUnwrap(configuration["NSExtensionAttributes"] as? [String: Any])
        let rule = try XCTUnwrap(attributes["NSExtensionActivationRule"] as? [String: Any])
        XCTAssertEqual(rule["NSExtensionActivationSupportsText"] as? Bool, true)
        XCTAssertEqual(rule["NSExtensionActivationDictionaryVersion"] as? Int, 2)
        XCTAssertGreaterThanOrEqual(rule["NSExtensionActivationSupportsImageWithMaxCount"] as? Int ?? 0, 10)
    }

    func testLargerBatchLoadsOnlyTheSelectedPhotoAtTheRequestedSize() async throws {
        var loads: [Int: [Int]] = [:]
        let photos = (0..<8).map { index in
            SharedPhoto { maxPixelSize in
                loads[index, default: []].append(maxPixelSize)
                return Data([1, 2, 3])
            }
        }
        XCTAssertTrue(loads.isEmpty)
        _ = try await photos[6].preview()
        XCTAssertEqual(loads, [6: [320]])

        _ = try await photos[6].analyze("", api: api(), access: access, language: .kannada)
        XCTAssertEqual(loads, [6: [320, 1600]])
    }

    func testSharedPhotoUsesExistingReaderWithoutCaptureID() async throws {
        let photo = SharedPhoto { _ in Data([1, 2, 3]) }
        let explanation = try await photo.analyze("", api: api(), access: access, language: .kannada)
        XCTAssertEqual(explanation, "Visible damage.\n\nCause unclear.")
    }

    func testSharedPhotoSendsAnExplicitQuestionAndShowsUncertainty() async throws {
        let photo = SharedPhoto { _ in Data([1, 2, 3]) }
        let explanation = try await photo.analyze(
            "What is visible?", api: api(), access: access, language: .english)
        XCTAssertEqual(explanation, "A damaged leaf.\n\nCause unclear.")
    }

    func testOlderServerReportsQuestionCapabilitySeparately() async throws {
        let photo = SharedPhoto { _ in Data([1, 2, 3]) }
        do {
            _ = try await photo.analyze(
                "What is visible?", api: api(host: "older.example.invalid"), access: access, language: .english)
            XCTFail("Expected the unavailable question capability")
        } catch VillageError.photoQuestionUnavailable {}
    }

    func testSharedPhotoUsesTheSelectedAnalysisModeWithAndWithoutAQuestion() async throws {
        let photo = SharedPhoto { _ in Data([1, 2, 3]) }
        let reading = try await photo.analyze("", api: api(), access: access, language: .kannada, mode: .think)
        let answer = try await photo.analyze(
            "What is visible?", api: api(), access: access, language: .english, mode: .advanced)
        XCTAssertEqual(reading, "Visible damage.\n\nCause unclear.")
        XCTAssertEqual(answer, "A damaged leaf.\n\nCause unclear.")
    }

    func testGroupAnalysisLoadsEveryPhotoAndReturnsOneAnswer() async throws {
        var loads: [Int] = []
        let photos = (1...3).map { marker in
            SharedPhoto { size in
                XCTAssertEqual(size, 1600)
                loads.append(marker)
                return Data([UInt8(marker)])
            }
        }
        let result = try await SharedPhoto.analyzeTogether(
            photos, question: "What do these photos show?", api: api(), access: access,
            language: .english, mode: .think)
        XCTAssertEqual(loads, [1, 2, 3])
        XCTAssertEqual(result, "The photos show the subject from three angles.\n\nOne is blurry.")
    }

    func testOlderServerDoesNotFallBackToInstantForASelectedMode() async throws {
        let photo = SharedPhoto { _ in Data([1, 2, 3]) }
        do {
            _ = try await photo.analyze(
                "", api: api(host: "older.example.invalid"), access: access, language: .kannada, mode: .think)
            XCTFail("Expected the unavailable analysis mode")
        } catch VillageError.analysisModeUnavailable {}
    }

    func testUnavailablePhotoServiceIsDistinctFromImportFailure() async throws {
        let photo = SharedPhoto { _ in Data([1, 2, 3]) }
        do {
            _ = try await photo.analyze(
                "", api: api(host: "unavailable.example.invalid"), access: access, language: .kannada)
            XCTFail("Expected the unavailable image service")
        } catch VillageError.unavailable {}
    }
}

private final class SharedPhotoProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertNil(request.value(forHTTPHeaderField: "X-VillageLens-Capture-ID"))
        let body: String
        var status = 200
        switch url.path {
        case "/api/read/3", "/api/read/analysis/think":
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-VillageLens-Output-Language"), "kn")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "image/jpeg")
            if url.host == "unavailable.example.invalid" { status = 503 }
            if url.host == "older.example.invalid" { status = 404 }
            body = #"{"spoken_sections":[{"text_kn":"Visible damage."}],"uncertainty_kn":"Cause unclear."}"#
        case "/api/read/ask", "/api/read/analysis/advanced/ask":
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-VillageLens-Output-Language"), "en")
            XCTAssertTrue(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data;") == true)
            if url.host == "older.example.invalid" { status = 404 }
            body = #"{"question":"What is visible?","answer_kn":"A damaged leaf.","uncertainty_kn":"Cause unclear."}"#
        case "/api/read/group/think":
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-VillageLens-Output-Language"), "en")
            XCTAssertTrue(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data;") == true)
            body = """
                {"question":"What do these photos show?", "answer_kn":"The photos show the subject from three angles.",
                "uncertainty_kn":"One is blurry.", "photo_count":3, "analysis_mode":"think"}
                """
        default:
            XCTFail("Unexpected photo request")
            body = "{}"
            status = 404
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
