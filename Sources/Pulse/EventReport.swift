import Foundation

extension HangEvent {
    /// A recovery with a real end boundary can be separated from upper bounds in old records.
    public var measuredDuration: TimeInterval? {
        guard phase == .recovered, let end = endedAtUptime,
              durationBasis == nil || durationBasis == "observed-runloop-boundary",
              startedAtUptime.isFinite, startedAtUptime >= 0, end.isFinite, end >= startedAtUptime,
              observedAtUptime.isFinite, end <= observedAtUptime else { return nil }
        let interval = end - startedAtUptime
        guard (interval * 1000).isFinite else { return nil }
        return interval
    }

    private var precedence: Int {
        switch phase {
        case .detected: return 0
        case .cancelled: return 1
        case .recovered: return measuredDuration == nil ? 2 : 3
        }
    }

    func accepts(_ next: HangEvent) -> Bool {
        if next.precedence != precedence { return next.precedence > precedence }
        return next.observedAtUptime >= observedAtUptime
    }

    /// Keep the first position for an ID. Session uptimes cannot be used to order different boots.
    public static func coalesced(_ records: [HangEvent]) -> [HangEvent] {
        var positions: [UUID: Int] = [:]
        var result: [HangEvent] = []
        for event in records {
            if let index = positions[event.id] {
                if result[index].accepts(event) { result[index] = event }
            } else {
                positions[event.id] = result.count
                result.append(event)
            }
        }
        return result
    }
}

public struct EventQuery {
    public let sessionID: UUID?
    public let phase: HangPhase?
    public let minimumDuration: TimeInterval

    public init(sessionID: UUID? = nil, phase: HangPhase? = nil, minimumDuration: TimeInterval = 0) {
        self.sessionID = sessionID
        self.phase = phase
        self.minimumDuration = minimumDuration
    }

    /// Minimum duration applies to the displayed interval, even when it is only an upper bound.
    public func matching(_ events: [HangEvent]) -> [HangEvent] {
        guard minimumDuration.isFinite, minimumDuration >= 0 else { return [] }
        return HangEvent.coalesced(events).filter { item in
            if let sessionID, item.evidence?.context.sessionID != sessionID { return false }
            if let phase, item.phase != phase { return false }
            let seconds = item.measuredDuration ?? item.duration
            return seconds.isFinite && seconds >= minimumDuration
        }
    }
}

/// Fixed, numeric whitelist. No wall clock, raw uptime, session identifiers, labels or system payload.
public struct EventSummary: Encodable, Equatable {
    public let schemaVersion: Int
    public let totalCount: Int
    public let detectedCount: Int
    public let cancelledCount: Int
    public let recoveredCount: Int
    public let measuredCount: Int
    public let unmeasuredRecoveryCount: Int
    public let p95Milliseconds: Double?
    public let maximumMilliseconds: Double?

    public init(events: [HangEvent], query: EventQuery = EventQuery()) {
        let selected = query.matching(events)
        schemaVersion = 1
        totalCount = selected.count
        var detected = 0
        var cancelled = 0
        var samples: [Double] = []
        for event in selected {
            switch event.phase {
            case .detected: detected += 1
            case .cancelled: cancelled += 1
            case .recovered:
                if let measured = event.measuredDuration { samples.append(measured * 1000) }
            }
        }
        detectedCount = detected
        cancelledCount = cancelled
        recoveredCount = selected.count - detected - cancelled
        measuredCount = samples.count
        unmeasuredRecoveryCount = recoveredCount - samples.count
        samples.sort()
        // Nearest rank, ceil(0.95 * n) == n - floor(n / 20).
        p95Milliseconds = samples.isEmpty ? nil : samples[samples.count - samples.count / 20 - 1]
        maximumMilliseconds = samples.last
    }

    public func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try atomicWrite(encoder.encode(self), to: url)
    }
}
