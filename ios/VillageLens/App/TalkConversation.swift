import Foundation

struct TalkTurnDetail: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    let speaker: TalkSpeaker
    let manual: Bool
    let usedVoiceProfile: Bool
    let target: TalkLanguage
    var usedLastSpeaker: Bool?
    var speakerIssue: TalkSpeakerIssue?
    var usedSpeakerHint: Bool?
    var usedLanguageCue: Bool?
    var detectedSource: TalkLanguage?
    var hasHindiText = false
    var transcript = ""
    var translation = ""
    var seconds: Double?
    var timing: TalkTurnTiming?
    var outcome = ""

    var source: TalkLanguage? { detectedSource == .english && hasHindiText ? .hindi : detectedSource }
    var hasText: Bool { !transcript.isEmpty || !translation.isEmpty }
}

struct TalkConversationStore {
    var directory = URL.applicationSupportDirectory.appending(path: "LiveTalk", directoryHint: .isDirectory)

    func load(for tester: String) throws -> [TalkTurnDetail] {
        let folder = try location(for: tester)
        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return []
        }
        let decoder = JSONDecoder()
        return try urls.filter { $0.pathExtension == "json" }.map {
            try decoder.decode(TalkTurnDetail.self, from: Data(contentsOf: $0))
        }.sorted { $0.date > $1.date }
    }

    func save(_ turn: TalkTurnDetail, for tester: String) throws {
        var folder = try location(for: tester)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let file = folder.appending(path: "\(turn.id.uuidString).json")
        try JSONEncoder().encode(turn).write(to: file, options: [.atomic, .completeFileProtection])
    }

    func clear(for tester: String) throws {
        let folder = try location(for: tester)
        do {
            try FileManager.default.removeItem(at: folder)
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return
        }
    }

    private func location(for tester: String) throws -> URL {
        guard Enrollment.testers.contains(tester) else { throw VillageError.enrollment }
        return directory.appending(path: tester, directoryHint: .isDirectory)
    }
}
