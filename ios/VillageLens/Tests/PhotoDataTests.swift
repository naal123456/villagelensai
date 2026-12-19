import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest

@testable import VillageLens

final class PhotoDataTests: XCTestCase {
    func testPhotoMenuRoutesLibraryCameraAndBothFileSources() {
        let sources = PhotoImportSource.allCases
        XCTAssertEqual(
            sources.map { $0.title(.english) },
            ["Photo Library", "Take Photo", "Choose File", "Google Drive (in Files)"])
        XCTAssertEqual(sources.map(\.picker), [.library, .camera, .files, .files])
    }

    func testLargeCameraPhotoPreviewAndUploadShareUprightDimensions() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 3200, height: 1600), format: format)
            .image { context in
                UIColor.blue.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 3200, height: 1600))
            }
        let data = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(
            destination, try XCTUnwrap(image.cgImage), [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let preview = try PhotoData.preview(data as Data)
        XCTAssertEqual(preview.size, CGSize(width: 1200, height: 2400))
        XCTAssertEqual(preview.imageOrientation, .up)
        let uploaded = try XCTUnwrap(UIImage(data: PhotoData.jpeg(preview)))
        XCTAssertEqual(uploaded.size, preview.size)
        XCTAssertEqual(uploaded.imageOrientation, .up)
    }

    func testSmallImportedPhotoDoesNotUpscaleAndInvalidDataFails() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 75, height: 100), format: format).image { _ in }
        let preview = try PhotoData.preview(XCTUnwrap(image.pngData()))
        XCTAssertEqual(preview.size, image.size)
        XCTAssertThrowsError(try PhotoData.preview(Data()))
    }

    func testFileImportReadsAnImageForTheSamePreviewPath() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: file) }
        let size = CGSize(width: 180, height: 90)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in }
        let bytes = try XCTUnwrap(image.pngData())
        try bytes.write(to: file)

        let imported = try PhotoData.readFile(file)
        XCTAssertEqual(imported, bytes)
        XCTAssertEqual(try PhotoData.preview(imported).size, size)
    }

    @MainActor func testCameraPhotoAppearsWhileUploadIsWaitingForAResponse() async throws {
        let requested = expectation(description: "Photo upload started")
        var upload: PendingPhotoUpload?
        PendingPhotoUpload.onRequest = {
            upload = $0
            requested.fulfill()
        }
        defer {
            upload?.finishWithServiceError()
            PendingPhotoUpload.onRequest = nil
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PendingPhotoUpload.self]
        let url = try XCTUnwrap(URL(string: "https://village-test.invalid"))
        let model = ReaderModel(
            api: VillageAPI(origin: url, configuration: configuration),
            enrollment: Enrollment(tester: "a3", cookie: "test-session", expiry: .distantFuture))
        let size = CGSize(width: 120, height: 60)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in }
        model.takePhoto(try XCTUnwrap(image.pngData()), imported: false)

        await fulfillment(of: [requested], timeout: 3)
        XCTAssertEqual(model.document?.image.size, size)
        XCTAssertNil(model.document?.initial)
        XCTAssertTrue(model.busy)
    }

    @MainActor func testPhotoLineReadsOriginalThenEnglishAndReadsAnEnglishLineOnce() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PhotoLineTranslation.self]
        let suite = "photo-line-test-\(UUID().uuidString)"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let model = ReaderModel(
            preferences: preferences,
            api: VillageAPI(configuration: configuration),
            enrollment: Enrollment(tester: "a3", cookie: "test-session", expiry: .distantFuture))
        let portuguese = "O museu abre todos os dias às nove horas."
        let english = "The museum opens every day at nine."
        let alreadyEnglish = "You can buy tickets at the main entrance."
        var spoken: [String] = []

        for (phrase, voice) in [(portuguese, "pt-PT"), (alreadyEnglish, "en-IN")] {
            try await model.readTextRegion(
                ReadingRegion(text: phrase, box: nil, language: voice), in: nil, meaning: true,
                allowContext: false
            ) { text, voice in
                spoken.append("\(voice ?? ""): \(text)")
            }
            XCTAssertEqual(model.textTranslation, phrase == portuguese ? english : nil)
        }
        XCTAssertEqual(
            spoken, ["pt-PT: \(portuguese)", "en-IN: \(english)", "en-IN: \(alreadyEnglish)"])
    }
}

private final class PhotoLineTranslation: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.path == "/api/translate"
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-VillageLens-Output-Language"), "en")
        let response = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(
            self, didLoad: Data(#"{"translation_kn":"The museum opens every day at nine."}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class PendingPhotoUpload: URLProtocol {
    static var onRequest: ((PendingPhotoUpload) -> Void)?

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.path == "/api/capture"
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        DispatchQueue.main.async { Self.onRequest?(self) }
    }

    override func stopLoading() {}

    func finishWithServiceError() {
        client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
    }
}
