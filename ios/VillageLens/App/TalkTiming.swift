import Foundation

struct TalkTurnTiming: Codable {
    var captureFinished: Double?
    var sent: Double?
    var transcriptReady: Double?
    var translationReady: Double?
    var audioReady: Double?
    var playbackStarted: Double?
}

struct TalkTurnClock {
    var speechEndedAt = ContinuousClock.now
    var captureFinishedAt: ContinuousClock.Instant?
    var sentAt: ContinuousClock.Instant?
    var transcriptReadyAt: ContinuousClock.Instant?
    var translationReadyAt: ContinuousClock.Instant?
    var audioReadyAt: ContinuousClock.Instant?

    var timing: TalkTurnTiming? {
        guard let captureFinishedAt else { return nil }
        return TalkTurnTiming(
            captureFinished: Self.seconds(from: speechEndedAt, to: captureFinishedAt),
            sent: relativeTime(sentAt), transcriptReady: relativeTime(transcriptReadyAt),
            translationReady: relativeTime(translationReadyAt), audioReady: relativeTime(audioReadyAt))
    }

    private func relativeTime(_ instant: ContinuousClock.Instant?) -> Double? {
        instant.map { Self.seconds(from: speechEndedAt, to: $0) }
    }

    static func seconds(from start: ContinuousClock.Instant, to end: ContinuousClock.Instant) -> Double {
        let duration = start.duration(to: end).components
        return max(0, Double(duration.seconds) + Double(duration.attoseconds) / 1e18)
    }
}

struct TalkPlaybackTiming: Equatable {
    let turnID: UUID
    let speechEndedAt: ContinuousClock.Instant
}

struct TalkLatencySummary {
    let count: Int
    let median: Double
    let p95: Double?

    init?(samples: [Double]) {
        let ordered = samples.sorted()
        guard !ordered.isEmpty else { return nil }
        count = ordered.count
        median = (ordered[(count - 1) / 2] + ordered[count / 2]) / 2
        p95 = count < 5 ? nil : ordered[Int(ceil(0.95 * Double(count))) - 1]
    }
}
