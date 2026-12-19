import AVFoundation
import CoreML
import Security
import SwiftUI

struct VoiceSample: Sendable {
    private(set) var pcm = Data()
    private(set) var activity: [Bool] = []
    private(set) var voicedPackets = 0

    mutating func append(_ frame: PCMFrame, voiced: Bool) {
        pcm.append(frame.bytes)
        activity.append(voiced)
        if voiced { voicedPackets += 1 }
    }

    var readyForTurn: Bool { voicedPackets >= 24 || activity.count >= 32 }
    var usableForTurn: Bool { voicedPackets >= 15 }
    var readyForProfile: Bool { voicedPackets >= 36 || activity.count >= 60 }
    var usableForProfile: Bool { voicedPackets >= 28 }
}

struct VoiceProfile: Codable, Sendable {
    static let dimensions = 256
    static let sampleCount = 2
    private let revision: Int
    private let references: [[Float]]

    init?(samples: [[Float]]) {
        let normalized = samples.compactMap(Self.normalize)
        guard normalized.count == Self.sampleCount, samples.count == normalized.count else { return nil }
        revision = 1
        references = normalized
    }

    var validated: VoiceProfile? {
        guard revision == 1 else { return nil }
        return VoiceProfile(samples: references)
    }

    var samplesAgree: Bool { references.allSatisfy { speaker(for: $0) == .mine } }

    func speaker(for candidate: [Float]) -> TalkSpeaker? {
        guard let candidate = Self.normalize(candidate) else { return nil }
        let scores = references.map { zip($0, candidate).reduce(Float.zero) { $0 + $1.0 * $1.1 } }
        guard let closest = scores.max(), let farthest = scores.min() else { return nil }
        // Leave an inconclusive range for short, noisy or mixed speech.
        if closest >= 0.60, farthest >= 0.40 { return .mine }
        if closest <= 0.27 { return .other }
        return nil
    }

    private static func normalize(_ vector: [Float]) -> [Float]? {
        guard vector.count == dimensions else { return nil }
        let norm = sqrt(vector.reduce(Float.zero) { $0 + $1 * $1 })
        guard norm.isFinite, norm > 0 else { return nil }
        return vector.map { $0 / norm }
    }
}

enum VoiceProfileStore {
    private static func query(_ tester: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "org.villagelens.reader.voice-profile",
            kSecAttrAccount as String: tester,
        ]
    }

    static func load(for tester: String) -> VoiceProfile? {
        var attributes = query(tester)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(attributes as CFDictionary, &result) == errSecSuccess,
            let data = result as? Data
        else { return nil }
        return (try? JSONDecoder().decode(VoiceProfile.self, from: data))?.validated
    }

    static func save(_ profile: VoiceProfile, for tester: String) throws {
        var attributes = query(tester)
        let data = try JSONEncoder().encode(profile)
        let status = SecItemUpdate(attributes as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            attributes[kSecValueData as String] = data
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess else { throw VillageError.unavailable }
        } else if status != errSecSuccess {
            throw VillageError.unavailable
        }
    }

    static func remove(for tester: String) throws {
        let status = SecItemDelete(query(tester) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw VillageError.unavailable }
    }
}

actor VoiceProfileEncoder {
    static let shared = VoiceProfileEncoder()
    private var model: MLModel?

    func prepare() throws {
        guard model == nil else { return }
        guard
            let modelURL = Bundle.main.url(
                forResource: "wespeaker_v2", withExtension: "mlmodelc", subdirectory: "Models")
        else { throw VillageError.unavailable }
        let configuration = MLModelConfiguration()
        #if targetEnvironment(simulator)
            configuration.computeUnits = .cpuOnly
        #endif
        model = try MLModel(contentsOf: modelURL, configuration: configuration)
    }

    func encode(_ sample: VoiceSample) throws -> [Float] {
        try Task.checkCancellation()
        guard sample.usableForTurn, sample.pcm.count == sample.activity.count * 3_200 else {
            throw VillageError.unavailable
        }
        try prepare()
        guard let model else { throw VillageError.unavailable }
        let waveform = try MLMultiArray(shape: [3, 160_000], dataType: .float32)
        let mask = try MLMultiArray(shape: [3, 589], dataType: .float32)
        // The waveform and activity mask repeat together in the first model slot.
        let samples = waveform.dataPointer.assumingMemoryBound(to: Float.self)
        samples.update(repeating: 0, count: waveform.count)
        sample.pcm.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
            for index in 0..<160_000 {
                let byte = (index * 2) % input.count
                let value = UInt16(input[byte]) | (UInt16(input[byte + 1]) << 8)
                samples[index] = Float(Int16(bitPattern: value)) / 32_768
            }
        }
        let activity = mask.dataPointer.assumingMemoryBound(to: Float.self)
        activity.update(repeating: 0, count: mask.count)
        for index in 0..<589 {
            let packet = index * 100 / 589 % sample.activity.count
            activity[index] = sample.activity[packet] ? 1 : 0
        }
        let input = try MLDictionaryFeatureProvider(dictionary: ["waveform": waveform, "mask": mask])
        let output = try model.prediction(from: input)
        guard let embedding = output.featureValue(for: "embedding")?.multiArrayValue,
            embedding.count == 3 * VoiceProfile.dimensions
        else { throw VillageError.unavailable }
        return (0..<VoiceProfile.dimensions).map { embedding[$0].floatValue }
    }
}

@MainActor
private final class VoiceProfileSetup: ObservableObject {
    @Published private(set) var saved: Bool
    @Published private(set) var samples: [[Float]] = []
    @Published private(set) var recording = false
    @Published private(set) var processing = false
    @Published private(set) var issue: Issue?
    @Published private(set) var checkResult: CheckResult?

    enum CheckResult {
        case matched, different, inconclusive

        init(_ speaker: TalkSpeaker?) {
            switch speaker {
            case .mine: self = .matched
            case .other: self = .different
            case nil: self = .inconclusive
            }
        }

        func message(_ language: ReaderLanguage) -> String {
            switch self {
            case .matched:
                language.label("Matched your saved voice.", "ಉಳಿಸಿದ ನಿಮ್ಮ ಧ್ವನಿ ಹೊಂದಿಕೆಯಾಗಿದೆ.")
            case .different:
                language.label("Voice differed from your profile.", "ಧ್ವನಿ ನಿಮ್ಮ ಪ್ರೊಫೈಲ್‌ಗಿಂತ ಭಿನ್ನವಾಗಿದೆ.")
            case .inconclusive:
                language.label(
                    "Voice match uncertain. Try again in a quieter spot.",
                    "ಧ್ವನಿ ಹೊಂದಿಕೆ ಖಚಿತವಾಗಿಲ್ಲ. ನಿಶ್ಯಬ್ದ ಸ್ಥಳದಲ್ಲಿ ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ.")
            }
        }
    }

    enum Issue {
        case microphone, shortSample, model, saving, removal, missingProfile, inconsistentSamples

        func message(_ language: ReaderLanguage) -> String {
            switch self {
            case .microphone:
                language.label("Allow microphone access in Settings and try again.", "ಸೆಟ್ಟಿಂಗ್‌ಗಳಲ್ಲಿ ಮೈಕ್ ಅನುಮತಿಸಿ ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ.")
            case .shortSample:
                language.label(
                    "Speak for a few more seconds and try this sample again.", "ಇನ್ನೂ ಕೆಲವು ಸೆಕೆಂಡು ಮಾತನಾಡಿ ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ.")
            case .model: language.label("Couldn’t process this sample. Try again.", "ಈ ಮಾದರಿಯನ್ನು ಸಂಸ್ಕರಿಸಲಾಗಲಿಲ್ಲ. ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ.")
            case .saving:
                language.label("Couldn’t save the voice profile. Try again.", "ಧ್ವನಿ ಪ್ರೊಫೈಲ್ ಉಳಿಸಲಾಗಲಿಲ್ಲ. ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ.")
            case .removal:
                language.label("Couldn’t remove the voice profile. Try again.", "ಧ್ವನಿ ಪ್ರೊಫೈಲ್ ತೆಗೆದುಹಾಕಲಾಗಲಿಲ್ಲ. ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ.")
            case .missingProfile:
                language.label("Set up a voice profile before checking your voice.", "ಧ್ವನಿ ಪರಿಶೀಲಿಸುವ ಮೊದಲು ಧ್ವನಿ ಪ್ರೊಫೈಲ್ ರಚಿಸಿ.")
            case .inconsistentSamples:
                language.label(
                    "The two samples didn’t match. Record both again with only your voice.",
                    "ಎರಡು ಮಾದರಿಗಳು ಹೊಂದಿಕೆಯಾಗಲಿಲ್ಲ. ನಿಮ್ಮ ಧ್ವನಿ ಮಾತ್ರ ಕೇಳುವಂತೆ ಎರಡನ್ನೂ ಮತ್ತೆ ಧ್ವನಿಮುದ್ರಿಸಿ.")
            }
        }
    }

    private let tester: String
    private let mic = TalkMicrophone()
    private var task: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var generation = UUID()

    init(tester: String) {
        self.tester = tester
        saved = VoiceProfileStore.load(for: tester) != nil
    }

    func checkVoice() {
        guard let profile = VoiceProfileStore.load(for: tester) else {
            saved = false
            issue = .missingProfile
            return
        }
        record(checking: profile)
    }

    func record(checking profile: VoiceProfile? = nil) {
        guard !recording, !processing, profile != nil || samples.count < VoiceProfile.sampleCount else { return }
        issue = nil
        checkResult = nil
        recording = true
        let expected = generation
        task = Task {
            guard await AVAudioApplication.requestRecordPermission() else {
                if expected == generation {
                    cancel()
                    issue = .microphone
                }
                return
            }
            guard expected == generation, !Task.isCancelled else { return }
            do { try mic.start() } catch {
                cancel()
                issue = .microphone
                return
            }
            // Closing the microphone finishes the stream even if the audio route stops delivering frames.
            timeout = Task {
                try? await Task.sleep(for: .seconds(12))
                guard expected == generation, !Task.isCancelled else { return }
                mic.stop()
            }
            var gate = TalkSpeechGate()
            var sample = VoiceSample()
            for await frame in mic.frames() {
                guard expected == generation, !Task.isCancelled else { return }
                if sample.activity.isEmpty {
                    guard let beginning = gate.detect(frame) else { continue }
                    for packet in beginning {
                        let voiced = profile == nil ? gate.isLoud(packet) : gate.hasContinuingSpeech(packet)
                        sample.append(packet, voiced: voiced)
                    }
                } else {
                    sample.append(frame, voiced: profile == nil ? gate.isLoud(frame) : gate.hasContinuingSpeech(frame))
                }
                if profile == nil ? sample.readyForProfile : sample.readyForTurn { break }
            }
            guard expected == generation, !Task.isCancelled else { return }
            timeout?.cancel()
            timeout = nil
            mic.stop()
            recording = false
            guard profile == nil ? sample.usableForProfile : sample.usableForTurn else {
                issue = .shortSample
                task = nil
                return
            }
            processing = true
            let features = try? await VoiceProfileEncoder.shared.encode(sample)
            guard expected == generation, !Task.isCancelled else { return }
            if let features {
                if let profile {
                    checkResult = CheckResult(profile.speaker(for: features))
                } else {
                    samples.append(features)
                }
            } else {
                issue = .model
            }
            processing = false
            task = nil
        }
    }

    func cancel(discard: Bool = false) {
        generation = UUID()
        task?.cancel()
        task = nil
        timeout?.cancel()
        timeout = nil
        if recording { mic.stop() }
        recording = false
        processing = false
        if discard { samples = [] }
    }

    func save() {
        guard let profile = VoiceProfile(samples: samples) else {
            samples = []
            issue = .model
            return
        }
        guard profile.samplesAgree else {
            samples = []
            issue = .inconsistentSamples
            return
        }
        do {
            try VoiceProfileStore.save(profile, for: tester)
            samples = []
            saved = true
            issue = nil
            checkResult = nil
        } catch { issue = .saving }
    }

    func remove() {
        do {
            try VoiceProfileStore.remove(for: tester)
            samples = []
            saved = false
            issue = nil
            checkResult = nil
        } catch { issue = .removal }
    }
}

struct VoiceProfileView: View {
    let language: ReaderLanguage
    @StateObject private var setup: VoiceProfileSetup
    @State private var replacing = false
    @State private var confirmingRemoval = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene

    init(tester: String, language: ReaderLanguage) {
        self.language = language
        _setup = StateObject(wrappedValue: VoiceProfileSetup(tester: tester))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if setup.saved, !replacing {
                        Label(language.label("Voice profile saved", "ಧ್ವನಿ ಪ್ರೊಫೈಲ್ ಉಳಿಸಲಾಗಿದೆ"), systemImage: "checkmark.circle")
                        checkControls
                    } else {
                        recordingControls
                    }
                    if let issue = setup.issue { Text(issue.message(language)).foregroundStyle(.secondary) }
                } footer: {
                    Text(
                        language.label(
                            "Live Talk uses this profile in Auto speaker mode. Your iPhone keeps the voice profile in its Keychain and discards the setup recordings.",
                            "ಲೈವ್ ಟಾಕ್‌ನ ಸ್ವಯಂ ಮಾತುಗಾರ ಮೋಡ್ ಈ ಪ್ರೊಫೈಲ್ ಬಳಸುತ್ತದೆ. ಐಫೋನ್ ಪ್ರೊಫೈಲ್ ಅನ್ನು ಕೀಚೈನ್‌ನಲ್ಲಿ ಉಳಿಸುತ್ತದೆ ಮತ್ತು ಸೆಟಪ್ ಧ್ವನಿಮುದ್ರಣಗಳನ್ನು ಅಳಿಸುತ್ತದೆ."))
                }
            }
            .navigationTitle(language.label("Voice profile", "ಧ್ವನಿ ಪ್ರೊಫೈಲ್"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.label("Done", "ಆಯಿತು")) { dismiss() }
                }
            }
            .confirmationDialog(
                language.label("Remove your voice profile?", "ಧ್ವನಿ ಪ್ರೊಫೈಲ್ ತೆಗೆದುಹಾಕುವುದೇ?"), isPresented: $confirmingRemoval,
                titleVisibility: .visible
            ) {
                Button(language.label("Remove voice profile", "ಧ್ವನಿ ಪ್ರೊಫೈಲ್ ತೆಗೆದುಹಾಕಿ"), role: .destructive) { setup.remove() }
            }
        }
        .onDisappear { setup.cancel(discard: true) }
        .onChange(of: scene) { _, phase in if phase == .background { setup.cancel(discard: true) } }
    }

    @ViewBuilder private var checkControls: some View {
        if setup.processing {
            ProgressView(language.label("Checking voice…", "ಧ್ವನಿ ಪರಿಶೀಲಿಸಲಾಗುತ್ತಿದೆ…"))
        } else if setup.recording {
            Text(language.label("Speak a full sentence at a natural pace.", "ಸಹಜ ವೇಗದಲ್ಲಿ ಒಂದು ಪೂರ್ಣ ವಾಕ್ಯ ಹೇಳಿ."))
            Button(language.label("Cancel recording", "ಧ್ವನಿಮುದ್ರಣ ರದ್ದುಗೊಳಿಸಿ")) { setup.cancel() }
        } else {
            Button(language.label("Check my voice", "ನನ್ನ ಧ್ವನಿ ಪರಿಶೀಲಿಸಿ"), systemImage: "waveform") {
                setup.checkVoice()
            }
            if let result = setup.checkResult {
                Text(result.message(language)).foregroundStyle(.secondary)
            }
            Button(language.label("Replace voice profile", "ಧ್ವನಿ ಪ್ರೊಫೈಲ್ ಬದಲಿಸಿ")) { replacing = true }
            Button(language.label("Remove voice profile", "ಧ್ವನಿ ಪ್ರೊಫೈಲ್ ತೆಗೆದುಹಾಕಿ"), role: .destructive) {
                confirmingRemoval = true
            }
        }
    }

    @ViewBuilder private var recordingControls: some View {
        if setup.samples.count == VoiceProfile.sampleCount {
            Button(language.label("Save voice profile", "ಧ್ವನಿ ಪ್ರೊಫೈಲ್ ಉಳಿಸಿ"), systemImage: "checkmark") {
                setup.save()
                if setup.issue == nil { replacing = false }
            }
        } else if setup.processing {
            ProgressView(language.label("Processing sample…", "ಮಾದರಿಯನ್ನು ಸಂಸ್ಕರಿಸಲಾಗುತ್ತಿದೆ…"))
        } else {
            let second = !setup.samples.isEmpty
            Text(
                second
                    ? language.label(
                        "Use Kannada or English and speak a different sentence for about five seconds.",
                        "ಕನ್ನಡ ಅಥವಾ ಇಂಗ್ಲಿಷ್‌ನಲ್ಲಿ ಬೇರೆ ವಾಕ್ಯವನ್ನು ಸುಮಾರು ಐದು ಸೆಕೆಂಡು ಮಾತನಾಡಿ.")
                    : language.label(
                        "Speak naturally in English or Kannada for about five seconds.",
                        "ಇಂಗ್ಲಿಷ್ ಅಥವಾ ಕನ್ನಡದಲ್ಲಿ ಸುಮಾರು ಐದು ಸೆಕೆಂಡು ಸಹಜವಾಗಿ ಮಾತನಾಡಿ."))
            if setup.recording {
                Label(language.label("Listening for your voice…", "ನಿಮ್ಮ ಧ್ವನಿಯನ್ನು ಕೇಳುತ್ತಿದೆ…"), systemImage: "mic.fill")
                Button(language.label("Cancel recording", "ಧ್ವನಿಮುದ್ರಣ ರದ್ದುಗೊಳಿಸಿ")) { setup.cancel() }
            } else {
                Button(
                    second
                        ? language.label("Record sample 2 of 2", "ಮಾದರಿ 2 ಧ್ವನಿಮುದ್ರಿಸಿ")
                        : language.label("Record sample 1 of 2", "ಮಾದರಿ 1 ಧ್ವನಿಮುದ್ರಿಸಿ"),
                    systemImage: "mic"
                ) { setup.record() }
            }
        }
        if replacing {
            Button(language.label("Keep existing profile", "ಹಳೆಯ ಪ್ರೊಫೈಲ್ ಉಳಿಸಿ")) {
                setup.cancel(discard: true)
                replacing = false
            }
        }
    }
}
