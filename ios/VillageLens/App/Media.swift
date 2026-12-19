import AVFoundation
import SwiftUI
import UIKit

@MainActor
final class AudioOutput: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var generation = 0
    private var pendingSpeech:
        (
            id: ObjectIdentifier, completion: CheckedContinuation<Void, Error>, onStart: (() -> Void)?
        )?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func stop(deactivateSession: Bool = true) {
        generation += 1
        player?.stop()
        player = nil
        if let pending = pendingSpeech {
            pendingSpeech = nil
            pending.completion.resume(throwing: CancellationError())
        }
        synthesizer.stopSpeaking(at: .immediate)
        if deactivateSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func play(_ data: Data, manageSession: Bool = true, onStart: (() -> Void)? = nil) async throws {
        stop(deactivateSession: manageSession)
        let current = generation
        if manageSession { try prepare() }
        let next = try AVAudioPlayer(data: data)
        player = next
        defer { if current == generation { stop(deactivateSession: manageSession) } }
        guard next.play() else { throw VillageError.unavailable }
        onStart?()
        while next.isPlaying && current == generation {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    func speak(
        _ text: String, voice: String, manageSession: Bool = true, onStart: (() -> Void)? = nil
    ) async throws {
        stop(deactivateSession: manageSession)
        let current = generation
        let utterance = AVSpeechUtterance(string: text)
        guard let selected = AVSpeechSynthesisVoice(language: voice == "cmn-CN" ? "zh-CN" : voice)
        else {
            throw VillageError.unavailable
        }
        utterance.voice = selected
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
        if manageSession { try prepare() }
        defer { if current == generation { stop(deactivateSession: manageSession) } }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (completion: CheckedContinuation<Void, Error>) in
                guard !Task.isCancelled else {
                    completion.resume(throwing: CancellationError())
                    return
                }
                pendingSpeech = (ObjectIdentifier(utterance), completion, onStart)
                synthesizer.speak(utterance)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                if self?.generation == current { self?.stop(deactivateSession: manageSession) }
            }
        }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance
    ) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let pending = self?.pendingSpeech, pending.id == id else { return }
            pending.onStart?()
        }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
    ) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.completeSpeech(id, cancelled: false) }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
    ) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.completeSpeech(id, cancelled: true) }
    }

    private func completeSpeech(_ id: ObjectIdentifier, cancelled: Bool) {
        guard let pending = pendingSpeech, pending.id == id else { return }
        pendingSpeech = nil
        if cancelled {
            pending.completion.resume(throwing: CancellationError())
        } else {
            pending.completion.resume()
        }
    }

    private func prepare() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio)
        try session.setActive(true)
    }
}

@MainActor
final class QuestionRecorder {
    private var recorder: AVAudioRecorder?
    private var location: URL?

    func start() async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw VillageError.microphone }
        try Task.checkCancellation()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement)
        try session.setActive(true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString + ".m4a")
        location = url
        do {
            let recorder = try AVAudioRecorder(
                url: url,
                settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000,
                    AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
                ])
            self.recorder = recorder
            guard recorder.record(forDuration: 15) else { throw VillageError.unavailable }
        } catch {
            cancel()
            throw error
        }
    }

    func finish() throws -> Data {
        guard let location else { throw VillageError.unavailable }
        recorder?.stop()
        defer { cancel() }
        let data = try Data(contentsOf: location)
        guard !data.isEmpty else { throw VillageError.unavailable }
        return data
    }

    func cancel() {
        let wasRecording = recorder != nil || location != nil
        recorder?.stop()
        recorder = nil
        if let location { try? FileManager.default.removeItem(at: location) }
        location = nil
        if wasRecording {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

struct PCMFrame: Sendable {
    let bytes: Data
    let level: Double
    var samples: Int { bytes.count / 2 }
}

struct PCMFrameAssembler {
    private(set) var pending = Data()
    private let packetBytes = 3_200

    mutating func append(_ data: Data) -> [PCMFrame] {
        guard data.count.isMultiple(of: 2) else { return [] }
        pending.append(data)
        var packets: [PCMFrame] = []
        while pending.count >= packetBytes {
            let bytes = Data(pending.prefix(packetBytes))
            pending.removeFirst(packetBytes)
            let energy = bytes.withUnsafeBytes { raw in
                stride(from: 0, to: raw.count, by: 2).reduce(0.0) { energy, index in
                    let bits = UInt16(raw[index]) | (UInt16(raw[index + 1]) << 8)
                    let value = Double(Int16(bitPattern: bits)) / 32768
                    return energy + value * value
                }
            }
            packets.append(PCMFrame(bytes: bytes, level: sqrt(energy / Double(packetBytes / 2))))
        }
        return packets
    }
}

// The audio callback and the UI share the stream gate. Each new turn starts
// with an empty queue so playback and the last turn cannot feed the microphone.
private final class TalkFrameGate: @unchecked Sendable {
    private let lock = NSLock()
    private var assembler = PCMFrameAssembler()
    private var continuation: AsyncStream<PCMFrame>.Continuation?

    var accepting: Bool { lock.withLock { continuation != nil } }

    func open() -> AsyncStream<PCMFrame> {
        let (stream, next) = AsyncStream.makeStream(
            of: PCMFrame.self, bufferingPolicy: .bufferingNewest(100))
        lock.withLock {
            continuation?.finish()
            assembler = PCMFrameAssembler()
            continuation = next
        }
        return stream
    }

    func close() {
        lock.withLock {
            continuation?.finish()
            continuation = nil
            assembler = PCMFrameAssembler()
        }
    }

    func append(_ data: Data) {
        lock.withLock {
            guard let continuation else { return }
            for packet in assembler.append(data) { continuation.yield(packet) }
        }
    }
}

@MainActor
final class TalkMicrophone {
    private let engine = AVAudioEngine()
    private let gate = TalkFrameGate()
    private var tapping = false

    var echoCancelled: Bool {
        if #available(iOS 18.2, *) {
            return AVAudioSession.sharedInstance().isEchoCancelledInputEnabled
        }
        return false
    }

    func start() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: .defaultToSpeaker)
        if #available(iOS 18.2, *), session.isEchoCancelledInputAvailable {
            try? session.setPrefersEchoCancelledInput(true)
        }
        try session.setActive(true)
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
            let target = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                channels: 1, interleaved: true),
            let converter = AVAudioConverter(from: format, to: target)
        else {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw VillageError.microphone
        }
        let gate = self.gate
        input.installTap(onBus: 0, bufferSize: 1_024, format: format) { buffer, _ in
            guard gate.accepting else { return }
            let capacity = AVAudioFrameCount(
                ceil(Double(buffer.frameLength) * 16_000 / format.sampleRate) + 16)
            guard let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
                return
            }
            var supplied = false
            var error: NSError?
            converter.convert(to: converted, error: &error) { _, status in
                if supplied {
                    status.pointee = .noDataNow
                    return nil
                }
                supplied = true
                status.pointee = .haveData
                return buffer
            }
            guard error == nil, let channel = converted.int16ChannelData?.pointee else { return }
            gate.append(
                Data(buffer: UnsafeBufferPointer(start: channel, count: Int(converted.frameLength))))
        }
        tapping = true
        do {
            engine.prepare()
            try engine.start()
        } catch {
            stop()
            throw error
        }
    }

    func frames() -> AsyncStream<PCMFrame> { gate.open() }

    func pause() { gate.close() }

    func stop() {
        pause()
        if tapping {
            engine.inputNode.removeTap(onBus: 0)
            tapping = false
            engine.stop()
            engine.reset()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

struct NativeCamera: View {
    let language: ReaderLanguage
    let onPhoto: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var camera = CameraController()
    @State private var zoom: CGFloat = 1

    var body: some View {
        ZStack {
            CameraPreview(camera: camera, ready: camera.ready)
                .gesture(
                    MagnifyGesture().onChanged { value in camera.zoom(zoom * value.magnification) }
                        .onEnded { value in zoom = min(5, max(1, zoom * value.magnification)) })
            if camera.ready {
                RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.75), lineWidth: 2)
                    .padding(.horizontal, 20).padding(.vertical, 150).allowsHitTesting(false)
            }
            VStack {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Label(language.label("Close", "ಮುಚ್ಚಿ"), systemImage: "xmark")
                    }
                    Spacer()
                }
                Spacer()
                if camera.taking {
                    ProgressView(language.label("Taking photo…", "ಫೋಟೋ ತೆಗೆಯುತ್ತಿದೆ…"))
                        .padding(12).background(.black.opacity(0.8), in: Capsule())
                } else if let problem = camera.problem {
                    Text(problem).foregroundStyle(.white).padding(12).background(
                        .black.opacity(0.8), in: Capsule())
                }
                Button {
                    camera.capture { result in
                        if case .success(let data) = result {
                            onPhoto(data)
                            dismiss()
                        }
                    }
                } label: {
                    Circle().fill(.white).padding(7).overlay(Circle().stroke(.white, lineWidth: 3))
                        .frame(width: 72, height: 72)
                }
                .disabled(!camera.ready || camera.taking)
                .opacity(camera.ready ? 1 : 0.5)
                .accessibilityLabel(language.label("Take photo", "ಫೋಟೋ ತೆಗೆಯಿರಿ"))
            }
            .padding(24).foregroundStyle(.white)
        }
        .background(.black)
        .task { await camera.start() }
        .onDisappear { camera.stop() }
    }
}

// Capture session and device operations run on the camera queue. The published
// UI state and still-photo callback are only touched on the main actor.
final class CameraController: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate,
    @unchecked Sendable
{
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "org.villagelens.camera")
    private var device: AVCaptureDevice?
    private var pendingCapture: (id: Int64, callback: (Result<Data, Error>) -> Void)?
    private var captureTimeout: Task<Void, Never>?
    @Published private(set) var ready = false
    @Published private(set) var taking = false
    @Published private(set) var problem: String?

    @MainActor func start() async {
        let authorized = await AVCaptureDevice.requestAccess(for: .video)
        guard !Task.isCancelled else { return }
        guard authorized else {
            problem = VillageError.camera.localizedDescription
            return
        }
        queue.async { [self] in
            do {
                if device == nil {
                    guard
                        let camera = AVCaptureDevice.default(
                            .builtInWideAngleCamera, for: .video, position: .back)
                    else { throw VillageError.camera }
                    let input = try AVCaptureDeviceInput(device: camera)
                    session.beginConfiguration()
                    defer { session.commitConfiguration() }
                    session.sessionPreset = .photo
                    guard session.canAddInput(input), session.canAddOutput(output) else {
                        throw VillageError.camera
                    }
                    session.addInput(input)
                    session.addOutput(output)
                    device = camera
                }
                session.startRunning()
                if let connection = output.connection(with: .video),
                    connection.isVideoRotationAngleSupported(90)
                {
                    connection.videoRotationAngle = 90
                }
                DispatchQueue.main.async { self.ready = self.session.isRunning }
            } catch {
                DispatchQueue.main.async { self.problem = VillageError.camera.localizedDescription }
            }
        }
    }

    @MainActor func stop() {
        captureTimeout?.cancel()
        captureTimeout = nil
        pendingCapture = nil
        taking = false
        ready = false
        queue.async { [self] in
            session.stopRunning()
        }
    }

    @MainActor func capture(_ callback: @escaping (Result<Data, Error>) -> Void) {
        guard ready, !taking else { return }
        // Configure the settings on the main actor, then hand them to the camera queue once.
        nonisolated(unsafe) let settings = AVCapturePhotoSettings(format: [
            AVVideoCodecKey: AVVideoCodecType.jpeg
        ])
        settings.photoQualityPrioritization = .speed
        let id = settings.uniqueID
        pendingCapture = (id, callback)
        problem = nil
        taking = true
        captureTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            self?.completeCapture(id: id, result: .failure(VillageError.unavailable))
        }
        queue.async { [self] in
            output.capturePhoto(with: settings, delegate: self)
        }
    }

    func focus(_ point: CGPoint) {
        queue.async { [self] in
            guard let device, (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.autoFocus) {
                device.focusPointOfInterest = point
                device.focusMode = .autoFocus
            }
            if device.isExposurePointOfInterestSupported,
                device.isExposureModeSupported(.continuousAutoExposure)
            {
                device.exposurePointOfInterest = point
                device.exposureMode = .continuousAutoExposure
            }
        }
    }

    func zoom(_ factor: CGFloat) {
        queue.async { [self] in
            guard let device, (try? device.lockForConfiguration()) != nil else { return }
            device.videoZoomFactor = min(device.maxAvailableVideoZoomFactor, 5, max(1, factor))
            device.unlockForConfiguration()
        }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?
    ) {
        let id = photo.resolvedSettings.uniqueID
        let result: Result<Data, Error>
        if error == nil, let data = photo.fileDataRepresentation() {
            result = .success(data)
        } else {
            result = .failure(error ?? VillageError.camera)
        }
        DispatchQueue.main.async {
            self.completeCapture(id: id, result: result)
        }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput, didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        guard let error else { return }
        let id = settings.uniqueID
        DispatchQueue.main.async { self.completeCapture(id: id, result: .failure(error)) }
    }

    @MainActor private func completeCapture(id: Int64, result: Result<Data, Error>) {
        guard let pendingCapture, pendingCapture.id == id else { return }
        self.pendingCapture = nil
        captureTimeout?.cancel()
        captureTimeout = nil
        taking = false
        if case .failure = result { problem = "Couldn’t take the photo. Try again." }
        pendingCapture.callback(result)
    }
}

struct CameraPreview: UIViewRepresentable {
    let camera: CameraController
    let ready: Bool

    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        var onFocus: ((CGPoint) -> Void)?

        @objc func focus(_ gesture: UITapGestureRecognizer) {
            let point = preview.captureDevicePointConverted(fromLayerPoint: gesture.location(in: self))
            onFocus?(point)
        }
    }

    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        view.preview.session = camera.session
        view.preview.videoGravity = .resizeAspectFill
        view.onFocus = camera.focus
        view.addGestureRecognizer(
            UITapGestureRecognizer(target: view, action: #selector(Preview.focus(_:))))
        return view
    }

    func updateUIView(_ view: Preview, context: Context) {
        if ready, let connection = view.preview.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
    }
}
