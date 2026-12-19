import AVFoundation
import SwiftUI
import WebRTC

struct LiveCameraTranscript {
    enum Speaker { case question, answer }

    struct Caption: Identifiable {
        let id = UUID()
        let speaker: Speaker
        var text: String
        var end: Int
    }

    private(set) var captions: [Caption] = []
    private(set) var replyDelay: Int?

    mutating func append(_ event: LiveCameraEvent) {
        let speaker: Speaker
        switch event.type {
        case "session.input_transcript.delta": speaker = .question
        case "session.output_transcript.delta": speaker = .answer
        default: return
        }
        guard let text = event.delta, !text.isEmpty,
            let start = event.startMs, let end = event.endMs, start >= 0, end >= start
        else { return }
        if let last = captions.last, last.speaker == speaker, start - last.end <= 1200 {
            captions[captions.count - 1].text += text
            captions[captions.count - 1].end = max(last.end, end)
        } else {
            if speaker == .answer, let question = captions.last, question.speaker == .question {
                replyDelay = start >= question.end ? start - question.end : nil
            }
            captions.append(Caption(speaker: speaker, text: text, end: end))
            if captions.count > 12 { captions.removeFirst() }
        }
    }
}

struct LiveStartup {
    private(set) var sessionStarted = false

    mutating func beginMedia() -> Bool {
        guard !sessionStarted else { return false }
        sessionStarted = true
        return true
    }

    func confirmsGuide(_ event: LiveCameraEvent) -> Bool {
        sessionStarted && event.type == "session.instructions.appended"
            && event.clientEventId == LiveShoppingLinkTool.instructionsID
    }
}

@MainActor
final class LiveCameraModel: ObservableObject {
    enum State: Equatable { case checking, unavailable, ready, connecting, running, stopping }

    @Published private(set) var state = State.checking
    @Published private(set) var preview: RTCVideoTrack?
    @Published private(set) var transcript = LiveCameraTranscript()
    @Published private(set) var shoppingLinks: [LiveShoppingLink] = []
    @Published private(set) var searchLinks: [LiveGuideLink] = []
    @Published private(set) var research: [LiveWebResult] = []
    @Published private(set) var endsAt: Date?
    @Published private(set) var note: String?
    @Published private(set) var analysisOptions: [AnalysisMode] = []
    @Published private(set) var sharedArea: LiveGuideArea?
    @Published var analysisMode: AnalysisMode

    private let api: VillageAPI
    private let access: Enrollment
    let language: ReaderLanguage
    private(set) var sessionSeconds = 60
    private var peer: LiveCameraPeer?
    private var startup: Task<Void, Never>?
    private var activation: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var finalization: Task<Void, Never>?
    private var handledLinkCalls: Set<String> = []
    private var webLookup = false
    private var liveStartup = LiveStartup()
    private var requestedArea: LiveGuideArea?

    init(api: VillageAPI, access: Enrollment, language: ReaderLanguage, mode: AnalysisMode = .instant) {
        self.api = api
        self.access = access
        self.language = language
        self.analysisMode = mode
    }

    func checkAvailability() async {
        state = .checking
        note = nil
        let config = try? await api.liveCameraConfig(access)
        guard !Task.isCancelled else { return }
        if let config, config.enabled, config.sessionSeconds > 0 {
            sessionSeconds = min(60, config.sessionSeconds)
            analysisOptions = AnalysisMode.allCases.filter { config.analysisModes?.contains($0.rawValue) == true }
            if !analysisOptions.contains(analysisMode) {
                analysisMode = analysisOptions.first ?? .instant
            }
            state = .ready
        } else {
            note =
                config == nil
                ? language.label(
                    "Couldn’t check Live Camera availability. Try again.", "ಲೈವ್ ಕ್ಯಾಮೆರಾ ಲಭ್ಯತೆ ಪರಿಶೀಲಿಸಲಾಗಲಿಲ್ಲ. ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ.")
                : language.label("Live Camera is disabled on this server.", "ಈ ಸರ್ವರ್‌ನಲ್ಲಿ ಲೈವ್ ಕ್ಯಾಮೆರಾ ಸಕ್ರಿಯವಾಗಿಲ್ಲ.")
            state = .unavailable
        }
    }

    func start(area: LiveGuideArea?) {
        guard state == .ready else { return }
        liveStartup = LiveStartup()
        requestedArea = area
        sharedArea = nil
        state = .connecting
        note = nil
        transcript = LiveCameraTranscript()
        shoppingLinks = []
        searchLinks = []
        research = []
        handledLinkCalls.removeAll()
        webLookup = Bundle.main.object(forInfoDictionaryKey: "VillageLensLiveWebSearch") as? String == "YES"
        let mode = analysisOptions.contains(analysisMode) ? analysisMode : nil
        startup = Task {
            do {
                if !(await AVCaptureDevice.requestAccess(for: .video)) {
                    throw VillageError.camera
                }
                try Task.checkCancellation()
                guard await AVAudioApplication.requestRecordPermission() else { throw VillageError.microphone }
                try Task.checkCancellation()
                let connection = LiveCameraPeer()
                peer = connection
                connection.onEvent = { [weak self, weak connection] event in
                    guard let self, let connection, peer === connection else { return }
                    receive(event, from: connection)
                }
                connection.onDisconnect = { [weak self, weak connection] in
                    guard let self, let connection, peer === connection else { return }
                    if state != .stopping { note = mediaConnectionError }
                    finish()
                }
                deadline = Task {
                    try? await Task.sleep(for: .seconds(35))
                    guard !Task.isCancelled else { return }
                    stop(
                        message: liveStartup.sessionStarted
                            ? language.label("Camera startup timed out.", "ಕ್ಯಾಮೆರಾ ಪ್ರಾರಂಭದ ಸಮಯ ಮೀರಿದೆ.") : mediaConnectionError)
                }
                let offer = try await connection.offer()
                let answer = try await api.startLiveCamera(offer, access: access, language: language, mode: mode)
                try Task.checkCancellation()
                try await connection.apply(answer)
            } catch VillageError.camera {
                if !Task.isCancelled {
                    stop(
                        message: language.label(
                            "Allow camera access in Settings to use Live Camera.",
                            "ಲೈವ್ ಕ್ಯಾಮೆರಾ ಬಳಸಲು ಸೆಟ್ಟಿಂಗ್‌ಗಳಲ್ಲಿ ಕ್ಯಾಮೆರಾ ಅನುಮತಿಸಿ."))
                }
            } catch VillageError.microphone {
                if !Task.isCancelled {
                    stop(
                        message: language.label(
                            "Allow microphone access in Settings to ask about the scene.",
                            "ದೃಶ್ಯದ ಬಗ್ಗೆ ಕೇಳಲು ಸೆಟ್ಟಿಂಗ್‌ಗಳಲ್ಲಿ ಮೈಕ್ರೊಫೋನ್ ಅನುಮತಿಸಿ."))
                }
            } catch {
                if !Task.isCancelled { stop(message: connectionError) }
            }
        }
    }

    private var connectionError: String {
        language.label(
            "Live Camera couldn’t connect. Try again.", "ಲೈವ್ ಕ್ಯಾಮೆರಾ ಸಂಪರ್ಕಿಸಲಾಗಲಿಲ್ಲ. ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ.")
    }

    private var mediaConnectionError: String {
        language.label(
            "Live lost its audio and video connection. Try switching between Wi-Fi and cellular.",
            "ಲೈವ್ ಆಡಿಯೊ ಮತ್ತು ವೀಡಿಯೊ ಸಂಪರ್ಕ ಕಡಿತಗೊಂಡಿದೆ. ವೈ-ಫೈ ಅಥವಾ ಮೊಬೈಲ್ ಡೇಟಾ ಬದಲಿಸಿ.")
    }

    private var searchUnavailable: String {
        language.label(
            "Live search setup failed. You can still ask about the camera view.",
            "ಲೈವ್ ಹುಡುಕಾಟ ಲಭ್ಯವಿಲ್ಲ. ಕ್ಯಾಮೆರಾ ದೃಶ್ಯದ ಬಗ್ಗೆ ಕೇಳಬಹುದು.")
    }

    private func receive(_ event: LiveCameraEvent, from connection: LiveCameraPeer) {
        switch event.type {
        case "session.started":
            guard state == .connecting, liveStartup.beginMedia() else { return }
            activate(connection)
            if !connection.send(LiveShoppingLinkTool.configuration(webLookup: webLookup, area: requestedArea)) {
                note = searchUnavailable
            }
        case "session.updated":
            guard liveStartup.sessionStarted, state == .connecting || state == .running,
                event.clientEventId
                    == (webLookup ? LiveShoppingLinkTool.webConfigureID : LiveShoppingLinkTool.configureID)
            else { return }
            if !connection.send(LiveShoppingLinkTool.instructions(webLookup: webLookup, area: requestedArea)) {
                note = searchUnavailable
            }
        case "session.instructions.appended":
            guard state == .connecting || state == .running, liveStartup.confirmsGuide(event)
            else { return }
            sharedArea = requestedArea
        case "response.event":
            guard state == .running else { return }
            if let result = LiveWebResult(event: event), !research.contains(where: { $0.id == result.id }) {
                research.insert(result, at: 0)
                return
            }
            guard let result = LiveShoppingLinkTool.result(for: event, area: sharedArea),
                handledLinkCalls.insert(result.callID).inserted
            else { return }
            if let link = result.link, !shoppingLinks.contains(where: { $0.id == link.id }) {
                shoppingLinks.insert(link, at: 0)
            }
            if let link = result.webLink, !searchLinks.contains(where: { $0.id == link.id }) {
                searchLinks.insert(link, at: 0)
            }
            if connection.send(result.message) {
                connection.send(LiveShoppingLinkTool.continuation)
            }
        case "session.closed":
            if state != .stopping {
                note = language.label("The session ended.", "ಅವಧಿ ಮುಗಿದಿದೆ.")
            }
            finish()
        case "error":
            if state == .connecting || state == .running,
                webLookup, event.error?.clientEventId == LiveShoppingLinkTool.webConfigureID
            {
                webLookup = false
                if !connection.send(LiveShoppingLinkTool.configuration(webLookup: false, area: requestedArea)) {
                    note = searchUnavailable
                }
                return
            }
            if state == .connecting || state == .running,
                LiveShoppingLinkTool.handlesError(clientEventID: event.error?.clientEventId)
            {
                note = searchUnavailable
                return
            }
            if state != .stopping {
                stop(
                    message: language.label(
                        "The Live service reported a session error. Try again.", "ಲೈವ್ ಸೇವೆಯಲ್ಲಿ ದೋಷ. ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ."))
            }
        default:
            if state == .running { transcript.append(event) }
        }
    }

    private func activate(_ connection: LiveCameraPeer) {
        activation = Task {
            do {
                try await connection.startMedia()
                guard !Task.isCancelled, peer === connection, state == .connecting else { return }
                preview = connection.video
                endsAt = Date().addingTimeInterval(Double(sessionSeconds))
                state = .running
                deadline?.cancel()
                deadline = Task {
                    try? await Task.sleep(for: .seconds(sessionSeconds))
                    guard !Task.isCancelled else { return }
                    stop(
                        message: language.label(
                            "The \(sessionSeconds)-second session limit was reached. Tap Start to continue.",
                            "\(sessionSeconds) ಸೆಕೆಂಡುಗಳ ಮಿತಿ ಮುಗಿಯಿತು. ಮುಂದುವರಿಸಲು ಪ್ರಾರಂಭಿಸಿ."))
                }
            } catch {
                if !Task.isCancelled {
                    stop(
                        message: language.label(
                            "Couldn’t start the rear camera. Close other camera apps and retry.",
                            "ಹಿಂಬದಿಯ ಕ್ಯಾಮೆರಾ ಪ್ರಾರಂಭಿಸಲಾಗಲಿಲ್ಲ. ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ."))
                }
            }
        }
    }

    func stop(message: String? = nil) {
        guard state == .connecting || state == .running else { return }
        note = message
        startup?.cancel()
        activation?.cancel()
        deadline?.cancel()
        preview = nil
        endsAt = nil
        requestedArea = nil
        sharedArea = nil
        peer?.stopMedia()
        if peer?.requestClose() == true {
            state = .stopping
            finalization = Task {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                finish()
            }
        } else {
            finish()
        }
    }

    private func finish() {
        startup?.cancel()
        startup = nil
        activation?.cancel()
        activation = nil
        deadline?.cancel()
        deadline = nil
        finalization?.cancel()
        finalization = nil
        peer?.disconnect()
        peer = nil
        requestedArea = nil
        sharedArea = nil
        liveStartup = LiveStartup()
        preview = nil
        endsAt = nil
        state = .ready
    }
}

struct LiveCameraView: View {
    @StateObject private var model: LiveCameraModel
    @StateObject private var currentCity: NearbyPlaces
    @State private var showNearby = false
    @Environment(\.scenePhase) private var scenePhase

    init(api: VillageAPI, access: Enrollment, language: ReaderLanguage, mode: AnalysisMode) {
        _model = StateObject(wrappedValue: LiveCameraModel(api: api, access: access, language: language, mode: mode))
        _currentCity = StateObject(wrappedValue: NearbyPlaces(language: language, cityOnly: true))
    }

    private var language: ReaderLanguage { model.language }
    private var title: String { language.label("Live Camera", "ಲೈವ್ ಕ್ಯಾಮೆರಾ") }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                controls
                if let preview = model.preview {
                    LiveCameraPreview(track: preview)
                        .frame(height: 280)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .accessibilityLabel(language.label("Live camera preview", "ಲೈವ್ ಕ್ಯಾಮೆರಾ ನೋಟ"))
                }
                if let note = model.note {
                    Text(note).foregroundStyle(.secondary)
                }
                ForEach(model.research) { result in
                    webResultCard(result)
                }
                ForEach(model.searchLinks) { link in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(link.search.title).font(.headline).textSelection(.enabled)
                        if let destination = link.destination {
                            Link(destination: destination) {
                                Label(link.handoff.label(language), systemImage: "arrow.up.right.square")
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        Link(destination: link.search.url) {
                            Label(
                                LiveGuideLink.Handoff.none.label(language),
                                systemImage: "arrow.up.right.square")
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                }
                ForEach(model.shoppingLinks) { link in
                    shoppingLinkCard(link)
                }
                if let delay = model.transcript.replyDelay {
                    let duration = (Double(delay) / 1000).formatted(.number.precision(.fractionLength(1)))
                    Text(language.label("Reply caption delay \(duration) s", "ಉತ್ತರದ ಪಠ್ಯ ವಿಳಂಬ \(duration) ಸೆ"))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                ForEach(model.transcript.captions) { caption in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(caption.speaker == .question ? language.label("You", "ನೀವು") : title)
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(caption.text).textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(14)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(language.label("Nearby", "ಹತ್ತಿರದ ಸ್ಥಳಗಳು"), systemImage: "location") {
                    model.stop(
                        message: language.label(
                            "Live Camera ended when you opened Nearby.", "ಹತ್ತಿರದ ಸ್ಥಳಗಳನ್ನು ತೆರೆದಾಗ ಲೈವ್ ಕ್ಯಾಮೆರಾ ಮುಗಿಯಿತು."))
                    showNearby = true
                }
            }
        }
        .sheet(isPresented: $showNearby) { NearbyPlacesView(language: language) }
        .task { await model.checkAvailability() }
        .onDisappear {
            currentCity.clearArea()
            model.stop()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                model.stop(
                    message: language.label(
                        "Live Camera ended when you switched apps.", "ಅಪ್ಲಿಕೇಶನ್ ಬದಲಾಯಿಸಿದಾಗ ಲೈವ್ ಕ್ಯಾಮೆರಾ ಮುಗಿಯಿತು."))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                == AVAudioSession.InterruptionType.began.rawValue
            {
                model.stop(
                    message: language.label(
                        "Live Camera ended when audio was interrupted.", "ಧ್ವನಿಗೆ ಅಡ್ಡಿಯಾದಾಗ ಲೈವ್ ಕ್ಯಾಮೆರಾ ಮುಗಿಯಿತು."))
            }
        }
    }

    private func shoppingLinkCard(_ link: LiveShoppingLink) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(link.title).font(.headline).textSelection(.enabled)
            if let author = link.author {
                Text(author).font(.subheadline).foregroundStyle(.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack { shoppingLinkActions(link) }
                VStack(alignment: .leading) { shoppingLinkActions(link) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    private func webResultCard(_ result: LiveWebResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(result.text).tint(.green)
            ForEach(result.links) { link in
                Link(destination: link.url) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(link.title, systemImage: "arrow.up.right.square")
                            .multilineTextAlignment(.leading)
                        Text(link.host).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private func shoppingLinkActions(_ link: LiveShoppingLink) -> some View {
        Link(destination: link.url) {
            Label(
                language.label("Open \(link.marketplace.name)", "\(link.marketplace.name) ತೆರೆಯಿರಿ"),
                systemImage: "arrow.up.right.square")
        }
        .buttonStyle(.borderedProminent)
        ShareLink(item: link.url) {
            Label(language.label("Share link", "ಲಿಂಕ್ ಹಂಚಿಕೊಳ್ಳಿ"), systemImage: "square.and.arrow.up")
        }
        .buttonStyle(.bordered)
    }

    @ViewBuilder private var controls: some View {
        switch model.state {
        case .checking:
            ProgressView(language.label("Checking availability…", "ಲಭ್ಯತೆ ಪರಿಶೀಲಿಸಲಾಗುತ್ತಿದೆ…"))
        case .unavailable:
            Button(language.label("Check again", "ಮತ್ತೆ ಪರಿಶೀಲಿಸಿ"), systemImage: "arrow.clockwise") {
                Task { await model.checkAvailability() }
            }.buttonStyle(.bordered)
        case .ready:
            if !model.analysisOptions.isEmpty {
                AnalysisModePicker(language: language, selection: $model.analysisMode, options: model.analysisOptions)
            }
            cityControls
            Text(
                language.label(
                    "Live sessions run for up to \(model.sessionSeconds) seconds.",
                    "ಪ್ರತಿ ಅವಧಿಯಲ್ಲಿ ಲೈವ್ ಕ್ಯಾಮೆರಾ \(model.sessionSeconds) ಸೆಕೆಂಡುಗಳವರೆಗೆ ಇರುತ್ತದೆ.")
            )
            .font(.caption).foregroundStyle(.secondary)
            Button(
                language.label("Start Live Camera", "ಲೈವ್ ಕ್ಯಾಮೆರಾ ಪ್ರಾರಂಭಿಸಿ"), systemImage: "video"
            ) {
                model.start(area: currentCity.area.flatMap(LiveGuideArea.init(city:)))
            }
            .buttonStyle(.borderedProminent)
            .disabled(currentCity.loading)
        case .connecting, .running:
            HStack {
                if model.state == .connecting {
                    ProgressView(language.label("Connecting…", "ಸಂಪರ್ಕಿಸಲಾಗುತ್ತಿದೆ…"))
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        Label(
                            language.label("Camera and mic on", "ಕ್ಯಾಮೆರಾ ಮತ್ತು ಮೈಕ್ ಸಕ್ರಿಯ"),
                            systemImage: "video.fill"
                        )
                        .foregroundStyle(.green)
                        if let area = model.sharedArea {
                            Label(area.city, systemImage: "location.fill")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let endsAt = model.endsAt {
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                let seconds = max(0, Int(ceil(endsAt.timeIntervalSince(context.date))))
                                Text(language.label("\(seconds)s left", "\(seconds) ಸೆಕೆಂಡು ಉಳಿದಿವೆ"))
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Spacer()
                Button(language.label("Stop", "ನಿಲ್ಲಿಸಿ"), systemImage: "stop.fill") { model.stop() }
                    .buttonStyle(.borderedProminent).tint(.red)
            }
        case .stopping:
            ProgressView(language.label("Ending session…", "ಅವಧಿ ಮುಗಿಯುತ್ತಿದೆ…"))
        }
    }

    private var cityControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            if currentCity.loading {
                HStack {
                    ProgressView(language.label("Finding your city…", "ನಿಮ್ಮ ನಗರವನ್ನು ಹುಡುಕಲಾಗುತ್ತಿದೆ…"))
                    Button(language.label("Cancel", "ರದ್ದು ಮಾಡಿ")) { currentCity.clearArea() }
                }
            } else if let city = currentCity.area {
                HStack {
                    Label(city, systemImage: "location.fill")
                    Button(language.label("Clear location", "ಸ್ಥಳ ತೆಗೆದುಹಾಕಿ")) { currentCity.clearArea() }
                }
            } else {
                Button(language.label("Use my location", "ನನ್ನ ಸ್ಥಳ ಬಳಸಿ"), systemImage: "location") {
                    currentCity.refresh()
                }
                .buttonStyle(.bordered)
            }
            Text(
                currentCity.notice
                    ?? language.label(
                        "Shares your city with Live for local searches.", "ಹತ್ತಿರದ ಹುಡುಕಾಟಗಳಿಗೆ ನಿಮ್ಮ ನಗರದ ಹೆಸರನ್ನು ಲೈವ್‌ಗೆ ಹಂಚುತ್ತದೆ.")
            )
            .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct LiveCameraPreview: UIViewRepresentable {
    let track: RTCVideoTrack

    func makeUIView(context: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView()
        view.videoContentMode = .scaleAspectFit
        track.add(view)
        return view
    }

    func updateUIView(_ view: RTCMTLVideoView, context: Context) {}

    func makeCoordinator() -> RTCVideoTrack { track }

    static func dismantleUIView(_ view: RTCMTLVideoView, coordinator: RTCVideoTrack) {
        coordinator.remove(view)
    }
}
