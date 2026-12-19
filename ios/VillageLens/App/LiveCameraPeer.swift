import AVFoundation
import Foundation
import WebRTC

struct LiveCameraEvent: Decodable {
    struct Response: Decodable {
        struct Item: Decodable {
            struct Content: Decodable {
                struct Annotation: Decodable {
                    let type: String
                    let url: String?
                    let title: String?
                    let startIndex: Int?
                    let endIndex: Int?
                }

                let type: String
                let text: String?
                let annotations: [Annotation]?
            }

            let type: String
            let id: String?
            let role: String?
            let content: [Content]?
            let name: String?
            let callId: String?
            let arguments: String?
        }

        let type: String
        let item: Item?
    }

    struct CommandError: Decodable {
        let code: String?
        let clientEventId: String?
    }

    let type: String
    let delta: String?
    let startMs: Int?
    let endMs: Int?
    var event: Response? = nil
    var clientEventId: String? = nil
    var error: CommandError? = nil
}

@MainActor
final class LiveCameraPeer: NSObject {
    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        let audio = RTCAudioSessionConfiguration.webRTC()
        audio.categoryOptions.insert(.defaultToSpeaker)
        RTCAudioSessionConfiguration.setWebRTC(audio)
        return RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory())
    }()
    private var connection: RTCPeerConnection?
    private var channel: RTCDataChannel?
    private var microphone: RTCAudioTrack?
    private var camera: RTCCameraVideoCapturer?
    private var decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    private(set) var video: RTCVideoTrack?
    var onEvent: ((LiveCameraEvent) -> Void)?
    var onDisconnect: (() -> Void)?

    func offer() async throws -> String {
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let factory = Self.factory
        let audioSession = RTCAudioSession.sharedInstance()
        audioSession.useManualAudio = true
        audioSession.isAudioEnabled = false
        guard let peer = factory.peerConnection(with: config, constraints: constraints, delegate: self) else {
            throw VillageError.unavailable
        }
        connection = peer

        let audio = factory.audioTrack(with: factory.audioSource(with: constraints), trackId: "camera-mic")
        audio.isEnabled = false
        guard peer.add(audio, streamIds: ["scene"]) != nil else { throw VillageError.unavailable }
        microphone = audio

        let videoSource = factory.videoSource()
        let video = factory.videoTrack(with: videoSource, trackId: "camera-video")
        let sendOnly = RTCRtpTransceiverInit()
        sendOnly.direction = .sendOnly
        sendOnly.streamIds = ["scene"]
        guard peer.addTransceiver(with: video, init: sendOnly) != nil else { throw VillageError.unavailable }
        self.video = video
        camera = RTCCameraVideoCapturer(delegate: videoSource)

        guard let events = peer.dataChannel(forLabel: "oai-events", configuration: RTCDataChannelConfiguration())
        else { throw VillageError.unavailable }
        events.delegate = self
        channel = events

        let offer = try await peer.offer(for: constraints)
        try await peer.setLocalDescription(offer)
        let deadline = ContinuousClock.now + .seconds(7)
        while peer.iceGatheringState != .complete, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        try Task.checkCancellation()
        guard peer.iceGatheringState == .complete, let sdp = peer.localDescription?.sdp,
            sdp.contains("m=video "), sdp.localizedCaseInsensitiveContains("H264/90000")
        else { throw VillageError.unavailable }
        return sdp
    }

    func apply(_ sdp: String) async throws {
        guard let connection else { throw CancellationError() }
        try await connection.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: sdp))
    }

    func startMedia() async throws {
        try await startCamera()
        try Task.checkCancellation()
        RTCAudioSession.sharedInstance().isAudioEnabled = true
        microphone?.isEnabled = true
    }

    private func startCamera() async throws {
        guard let camera,
            let device = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position == .back }),
            let format = RTCCameraVideoCapturer.supportedFormats(for: device).min(by: {
                Self.distanceFromPreviewSize($0) < Self.distanceFromPreviewSize($1)
            }),
            let rate = format.videoSupportedFrameRateRanges.first
        else { throw VillageError.camera }
        let fps = max(Int(rate.minFrameRate.rounded(.up)), Int(min(24, rate.maxFrameRate)))
        try await camera.startCapture(with: device, format: format, fps: fps)
    }

    private static func distanceFromPreviewSize(_ format: AVCaptureDevice.Format) -> Int {
        let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        return abs(Int(size.width) - 1280) + abs(Int(size.height) - 720)
    }

    func stopMedia() {
        microphone?.isEnabled = false
        RTCAudioSession.sharedInstance().isAudioEnabled = false
        video?.isEnabled = false
        for receiver in connection?.receivers ?? [] { receiver.track?.isEnabled = false }
        camera?.stopCapture()
    }

    func requestClose() -> Bool {
        send(["type": "session.close"])
    }

    @discardableResult
    func send(_ event: [String: Any]) -> Bool {
        guard let channel, channel.readyState == .open,
            let data = try? JSONSerialization.data(withJSONObject: event)
        else { return false }
        return channel.sendData(RTCDataBuffer(data: data, isBinary: false))
    }

    func disconnect() {
        stopMedia()
        channel?.delegate = nil
        channel?.close()
        channel = nil
        connection?.delegate = nil
        connection?.close()
        connection = nil
        RTCAudioSession.sharedInstance().useManualAudio = false
        microphone = nil
        camera = nil
        video = nil
    }
}

extension LiveCameraPeer: RTCPeerConnectionDelegate, RTCDataChannelDelegate {
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange state: RTCIceConnectionState) {
        guard state == .failed || state == .closed else { return }
        Task { @MainActor [weak self] in
            guard let self, connection === peerConnection else { return }
            onDisconnect?()
        }
    }

    nonisolated func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        guard dataChannel.readyState == .closed else { return }
        Task { @MainActor [weak self] in
            guard let self, channel === dataChannel else { return }
            onDisconnect?()
        }
    }

    nonisolated func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        guard !buffer.isBinary else { return }
        let data = buffer.data
        Task { @MainActor [weak self] in
            guard let self, channel === dataChannel,
                let event = try? decoder.decode(LiveCameraEvent.self, from: data)
            else { return }
            onEvent?(event)
        }
    }

    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange state: RTCSignalingState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    nonisolated func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange state: RTCIceGatheringState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}
