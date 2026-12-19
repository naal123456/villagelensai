import UIKit
import UniformTypeIdentifiers

struct IncomingItems {
    var messages: [String] = []
    var photos: [SharedPhoto] = []

    var text: String { MessageTranslation.joinMessages(messages) }
    var isEmpty: Bool { text.isEmpty && photos.isEmpty }

    @MainActor
    static func shared(from board: UIPasteboard, change: Int) -> Self? {
        let type = ShareClipboard.itemType.identifier
        guard ShareClipboard.pendingChange(on: board, after: -1) == change else { return nil }
        var items = Self()
        for data in board.data(forPasteboardType: type, inItemSet: nil) ?? [] {
            switch ShareClipboard.Item(data: data) {
            case .text(let text): items.messages.append(text)
            case .image(let bytes): items.photos.append(SharedPhoto { try photoJPEG(bytes, size: $0) })
            case nil: break
            }
        }
        guard board.changeCount == change, !items.isEmpty else { return nil }
        return items
    }

    @MainActor
    static func paste(from board: UIPasteboard) async -> Self {
        if let change = ShareClipboard.pendingChange(on: board, after: -1) {
            return shared(from: board, change: change) ?? Self()
        }
        let values = board.items
        let providers = board.itemProviders
        var items = Self()
        for index in 0..<max(values.count, providers.count) {
            guard !Task.isCancelled else { return items }
            let entry = index < values.count ? values[index] : [:]
            let provider = index < providers.count ? providers[index] : nil
            let plain = entry.first { UTType($0.key)?.conforms(to: .plainText) == true }?.value
            if let text = plain as? String {
                items.messages.append(text)
            } else if let provider, let text = await loadText(provider) {
                items.messages.append(text)
            }

            let picture = entry.first { UTType($0.key)?.conforms(to: .image) == true }?.value
            if let data = picture as? Data {
                items.photos.append(SharedPhoto { try photoJPEG(data, size: $0) })
            } else if let image = picture as? UIImage {
                items.photos.append(SharedPhoto { try photoJPEG(PhotoData.jpeg(image), size: $0) })
            } else if let provider, provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                items.photos.append(SharedPhoto { try await loadPhoto(provider, size: $0) })
            }
        }
        return items
    }

    static func read(_ providers: [NSItemProvider]) async -> Self {
        var items = Self()
        for provider in providers {
            guard !Task.isCancelled else { return items }
            if let text = await loadText(provider), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                items.messages.append(text)
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                items.photos.append(SharedPhoto { try await loadPhoto(provider, size: $0) })
            }
        }
        return items
    }

    private static func loadText(_ provider: NSItemProvider) async -> String? {
        if provider.canLoadObject(ofClass: NSString.self) {
            let text: String? = await withCheckedContinuation { continuation in
                _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                    continuation.resume(returning: object as? String)
                }
            }
            if let text, !text.isEmpty { return text }
        }
        guard provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
            let data = await loadData(provider, type: UTType.plainText.identifier)
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func loadPhoto(_ provider: NSItemProvider, size: Int) async throws -> Data {
        let type =
            provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true }
            ?? UTType.image.identifier
        let file: Data? = await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                // The temporary file exists only during the provider callback.
                continuation.resume(returning: url.flatMap { try? PhotoData.sharedJPEG(from: $0, maxPixelSize: size) })
            }
        }
        if let file { return file }
        try Task.checkCancellation()
        if let bytes = await loadData(provider, type: type), let jpeg = try? photoJPEG(bytes, size: size) {
            return jpeg
        }
        try Task.checkCancellation()
        guard provider.canLoadObject(ofClass: UIImage.self) else { throw VillageError.invalidImage }
        let image: UIImage? = await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: UIImage.self) { value, _ in
                continuation.resume(returning: value as? UIImage)
            }
        }
        guard let image else { throw VillageError.invalidImage }
        return try photoJPEG(PhotoData.jpeg(image), size: size)
    }

    private static func photoJPEG(_ bytes: Data, size: Int) throws -> Data {
        guard bytes.count <= 20 * 1024 * 1024 else { throw VillageError.invalidImage }
        return try PhotoData.jpeg(PhotoData.preview(bytes, maxPixelSize: size))
    }

    private static func loadData(_ provider: NSItemProvider, type: String) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }
}

enum ShareClipboard {
    static let itemType = UTType(exportedAs: "org.villagelens.reader.share-item", conformingTo: .data)
    static let lastImportedKey = "villagelens.home-imported-pasteboard-change.v1"
    static let capacity = 24 * 1024 * 1024

    static func pendingChange(on board: UIPasteboard, after previous: Int) -> Int? {
        let change = board.changeCount
        guard change != previous, board.contains(pasteboardTypes: [itemType.identifier]) else { return nil }
        return change
    }

    enum Item: Equatable {
        case text(String)
        case image(Data)

        var data: Data {
            switch self {
            case .text(let text): Data([0]) + Data(text.utf8)
            case .image(let bytes): Data([1]) + bytes
            }
        }

        init?(data: Data) {
            guard data.count > 1, data.count <= ShareClipboard.capacity else { return nil }
            switch data.first {
            case 0:
                guard let text = String(data: data.dropFirst(), encoding: .utf8) else { return nil }
                self = .text(text)
            case 1: self = .image(Data(data.dropFirst()))
            default: return nil
            }
        }
    }

    static func handoff(_ items: IncomingItems) async throws -> [Data] {
        let text = items.text
        var payloads = text.isEmpty ? [] : [Item.text(text).data]
        var bytes = payloads.first?.count ?? 0
        guard bytes <= capacity else { throw CocoaError(.fileWriteOutOfSpace) }
        for photo in items.photos {
            try Task.checkCancellation()
            let image = Item.image(try await photo.load(1600)).data
            bytes += image.count
            guard bytes <= capacity else { throw CocoaError(.fileWriteOutOfSpace) }
            payloads.append(image)
        }
        return payloads
    }
}
