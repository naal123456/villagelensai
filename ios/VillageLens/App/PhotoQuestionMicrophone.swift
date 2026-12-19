import Speech
import SwiftUI

struct PhotoQuestionMicrophone: View {
    @Binding var text: String
    let language: ReaderLanguage

    @Environment(\.scenePhase) private var scenePhase
    @State private var recorder = QuestionRecorder()
    @State private var recognizer: SFSpeechRecognizer?
    @State private var recognition: SFSpeechRecognitionTask?
    @State private var task: Task<Void, Never>?
    @State private var deadline: Task<Void, Never>?
    @State private var audioFile: URL?
    @State private var operation: UUID?
    @State private var state = Phase.ready
    @State private var issue: String?

    private enum Phase { case ready, requesting, recording, transcribing }

    var body: some View {
        Button(action: handleTap) {
            Group {
                if state == .requesting || state == .transcribing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: state == .recording ? "stop.fill" : "mic")
                        .foregroundStyle(state == .recording ? Color.red : Color.accentColor)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(
            state == .recording
                ? language.label("Finish dictation", "ಧ್ವನಿ ನಮೂದನ್ನು ಮುಗಿಸಿ")
                : state == .transcribing || state == .requesting
                    ? language.label("Cancel dictation", "ಧ್ವನಿ ನಮೂದನ್ನು ರದ್ದುಮಾಡಿ")
                    : language.label("Dictate question", "ಪ್ರಶ್ನೆಯನ್ನು ಮಾತಿನಲ್ಲಿ ಹೇಳಿ")
        )
        .alert(
            language.label("Question microphone", "ಪ್ರಶ್ನೆಯ ಮೈಕ್ರೊಫೋನ್"),
            isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })
        ) {
            Button(language.label("OK", "ಸರಿ"), role: .cancel) { issue = nil }
        } message: {
            Text(issue ?? "")
        }
        .onDisappear { cancel() }
        .onChange(of: scenePhase) { _, value in if value == .background { cancel() } }
    }

    private func handleTap() {
        switch state {
        case .ready: start()
        case .recording: finish()
        case .requesting, .transcribing: cancel()
        }
    }

    private func start() {
        let id = UUID()
        operation = id
        state = .requesting
        task = Task {
            let allowed = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
            guard operation == id, !Task.isCancelled else { return }
            guard allowed else {
                fail(
                    language.label(
                        "Allow Speech Recognition in Settings to dictate a question.",
                        "ಪ್ರಶ್ನೆಯನ್ನು ಮಾತಿನಲ್ಲಿ ಹೇಳಲು ಸೆಟ್ಟಿಂಗ್‌ಗಳಲ್ಲಿ ಧ್ವನಿ ಗುರುತಿಸುವಿಕೆ ಅನುಮತಿಸಿ."))
                return
            }
            guard let speech = SFSpeechRecognizer(locale: Locale(identifier: language.voice)), speech.isAvailable else {
                fail(unavailableMessage)
                return
            }
            recognizer = speech
            do {
                try await recorder.start()
                guard operation == id, !Task.isCancelled else { return }
                state = .recording
                deadline = Task {
                    try? await Task.sleep(for: .seconds(15))
                    if !Task.isCancelled, operation == id, state == .recording { finish() }
                }
            } catch {
                guard operation == id, !Task.isCancelled else { return }
                fail((error as? VillageError)?.errorDescription ?? unavailableMessage)
            }
        }
    }

    private func finish() {
        guard let id = operation, let recognizer else { return }
        deadline?.cancel()
        do {
            let bytes = try recorder.finish()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
            audioFile = url
            try bytes.write(to: url, options: .completeFileProtection)
            let request = SFSpeechURLRecognitionRequest(url: url)
            request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
            request.shouldReportPartialResults = false
            state = .transcribing
            recognition = recognizer.recognitionTask(with: request) { result, error in
                let draft = result?.isFinal == true ? result?.bestTranscription.formattedString : nil
                Task { @MainActor in
                    guard operation == id else { return }
                    if let draft, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        text = draft
                        cancel()
                    } else if error != nil {
                        fail(unavailableMessage)
                    }
                }
            }
            deadline = Task {
                try? await Task.sleep(for: .seconds(20))
                if !Task.isCancelled, operation == id { fail(unavailableMessage) }
            }
        } catch {
            fail(unavailableMessage)
        }
    }

    private var unavailableMessage: String {
        language.label(
            "Couldn’t turn that recording into text. Try again or type the question.",
            "ಧ್ವನಿಯನ್ನು ಪಠ್ಯಕ್ಕೆ ಪರಿವರ್ತಿಸಲಾಗಲಿಲ್ಲ. ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ ಅಥವಾ ಪ್ರಶ್ನೆ ಟೈಪ್ ಮಾಡಿ.")
    }

    private func fail(_ message: String) {
        cancel()
        issue = message
    }

    private func cancel() {
        operation = nil
        task?.cancel()
        deadline?.cancel()
        recognition?.cancel()
        recorder.cancel()
        if let audioFile { try? FileManager.default.removeItem(at: audioFile) }
        task = nil
        deadline = nil
        recognition = nil
        recognizer = nil
        audioFile = nil
        state = .ready
    }
}
