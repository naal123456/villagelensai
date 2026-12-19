import UniformTypeIdentifiers
import XCTest

@testable import VillageLens

final class HomeInputTests: XCTestCase {
    func testPastingStartsTranslationAndPreservesAllPastedMessages() throws {
        var input = InlineTranslation()
        input.paste("First message")
        let first = try XCTUnwrap(input.request)
        input.paste("Second message")
        let second = try XCTUnwrap(input.request)
        input.finish(first, outcome: .success("Outdated"))

        XCTAssertEqual(second.text, "First message\n\nSecond message")
        XCTAssertEqual(second.target, "kn")
        XCTAssertNil(input.output)
        XCTAssertEqual(input.request, second)

        input.select("en")
        XCTAssertEqual(input.request?.text, second.text)
        XCTAssertEqual(input.request?.target, "en")
        input.edit("")
        XCTAssertNil(input.request)
    }

    @MainActor
    func testMixedShareRoundTripsThroughTheSystemPasteboard() async throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 16))
        let image = renderer.image { context in context.fill(CGRect(x: 0, y: 0, width: 32, height: 16)) }
        let bytes = try PhotoData.jpeg(image)
        let items = IncomingItems(messages: ["First", "Second"], photos: [SharedPhoto { _ in bytes }])
        let payloads = try await ShareClipboard.handoff(items)
        let name = UIPasteboard.Name(rawValue: "org.villagelens.reader.tests.\(UUID())")
        let pasteboard = try XCTUnwrap(UIPasteboard(name: name, create: true))
        defer { UIPasteboard.remove(withName: name) }
        pasteboard.setItems(payloads.map { [ShareClipboard.itemType.identifier: $0] }, options: [.localOnly: true])

        let change = try XCTUnwrap(ShareClipboard.pendingChange(on: pasteboard, after: -1))
        let pasted = try XCTUnwrap(IncomingItems.shared(from: pasteboard, change: change))
        XCTAssertEqual(pasted.text, "First\n\nSecond")
        XCTAssertEqual(pasted.photos.count, 1)
        let photo = try XCTUnwrap(pasted.photos.first)
        let preview = try await photo.preview()
        XCTAssertNotNil(UIImage(data: preview))
        XCTAssertNil(ShareClipboard.pendingChange(on: pasteboard, after: change))

        pasteboard.string = "Something copied after the share"
        XCTAssertNil(ShareClipboard.pendingChange(on: pasteboard, after: -1))
        XCTAssertNil(IncomingItems.shared(from: pasteboard, change: change))
    }

    func testOrdinaryTextPasteDoesNotNeedTheShareFormat() async {
        let items = await IncomingItems.read([
            NSItemProvider(object: "First" as NSString), NSItemProvider(object: "Second" as NSString),
        ])
        XCTAssertEqual(items.text, "First\n\nSecond")
        XCTAssertTrue(items.photos.isEmpty)
    }

    @MainActor
    func testOrdinaryPhotoCanBePastedWithText() async throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 16))
        let image = renderer.image { context in context.fill(CGRect(x: 0, y: 0, width: 32, height: 16)) }
        let pasteboard = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        pasteboard.setItems(
            [[UTType.utf8PlainText.identifier: "Plain text"], [UTType.jpeg.identifier: try PhotoData.jpeg(image)]],
            options: [.localOnly: true])

        let pasted = await IncomingItems.paste(from: pasteboard)
        XCTAssertEqual(pasted.text, "Plain text")
        let photo = try XCTUnwrap(pasted.photos.first)
        let preview = try await photo.preview()
        XCTAssertNotNil(UIImage(data: preview))
    }
}
