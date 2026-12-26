import Foundation

public enum ArchiveError: Error {
    case fileTooLarge
    case recordTooLarge
    case invalidPayload
}

/// One instance per URL. Call on a background queue. Atomic replacement is not fsync durability.
public final class EventArchive {
    private let url: URL
    private let limit: Int
    private let maxBytes: Int
    private let maxAge: TimeInterval
    private let lock = NSLock()

    public init(url: URL, limit: Int = 100, maxBytes: Int = 4 * 1024 * 1024,
                maxAge: TimeInterval = 7 * 24 * 3600) {
        precondition((1...10000).contains(limit) && maxBytes > 0 && maxAge.isFinite && maxAge > 0)
        self.url = url; self.limit = limit; self.maxBytes = maxBytes; self.maxAge = maxAge
    }

    public func load() throws -> [HangEvent] {
        lock.lock(); defer { lock.unlock() }
        return try read()
    }

    private func read() throws -> [HangEvent] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([HangEvent].self, from: boundedRead(url, maxBytes: maxBytes))
    }

    public func append(_ event: HangEvent) throws { try append(contentsOf: [event]) }

    /// Batch updates into one write. A failed encode/oversized record leaves the old file untouched.
    public func append(contentsOf updates: [HangEvent], now: Date = Date()) throws {
        guard !updates.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let old = try read()
        // Keep only indices while merging. A large batch must not build a second, unbounded
        // copy of every encoded record just to retain a small suffix.
        var positions: [UUID: Int] = [:]
        var sources: [Int] = []
        func event(_ index: Int) -> HangEvent {
            index < old.count ? old[index] : updates[index - old.count]
        }
        for i in 0..<(old.count + updates.count) {
            let candidate = event(i)
            if let position = positions[candidate.id] {
                if event(sources[position]).accepts(candidate) { sources[position] = i }
            } else {
                positions[candidate.id] = sources.count
                sources.append(i)
            }
        }
        var output = JSONArraySuffix(maxBytes: maxBytes)
        var checked = Set<Int>()
        for i in sources.reversed() {
            let item = event(i)
            if let date = item.evidence?.context.capturedAt, now.timeIntervalSince(date) > maxAge { continue }
            let bytes = try encoder.encode(item)
            if i >= old.count {
                guard maxBytes >= 2 && bytes.count <= maxBytes - 2 else { throw ArchiveError.recordTooLarge }
                checked.insert(i - old.count)
            }
            guard output.prepend(bytes), output.count < limit else { break }
        }
        // Even a superseded or expired input must fail the whole batch if it cannot be stored alone.
        for i in updates.indices where !checked.contains(i) {
            guard maxBytes >= 2, try encoder.encode(updates[i]).count <= maxBytes - 2 else {
                throw ArchiveError.recordTooLarge
            }
        }
        try atomicWrite(output.data(), to: url)
    }
}

/// JSON arrays cost two brackets plus one comma per additional row. Store the longest fitting suffix.
struct JSONArraySuffix {
    private let maxBytes: Int
    private var size = 2
    private var rows: [Data] = []
    var count: Int { rows.count }

    init(maxBytes: Int) { self.maxBytes = maxBytes }

    mutating func prepend(_ data: Data) -> Bool {
        let comma = rows.isEmpty ? 0 : 1
        guard data.count <= maxBytes - size - comma else { return false }
        rows.append(data)
        size += data.count + comma
        return true
    }

    func data() -> Data {
        var result = Data(capacity: size)
        result.append(0x5B)
        for (i, row) in rows.reversed().enumerated() {
            if i != 0 { result.append(0x2C) }
            result.append(row)
        }
        result.append(0x5D)
        return result
    }
}

func boundedRead(_ url: URL, maxBytes: Int) throws -> Data {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var data = Data()
    while data.count <= maxBytes {
        let requested = min(65_536, maxBytes - data.count) + 1
        guard let chunk = try handle.read(upToCount: requested), !chunk.isEmpty else { break }
        data.append(chunk)
    }
    guard data.count <= maxBytes else { throw ArchiveError.fileTooLarge }
    return data
}

func atomicWrite(_ data: Data, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url, options: .atomic)
    #if os(iOS)
    try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                         ofItemAtPath: url.path)
    #endif
}

/// Records stay available while a snapshot is written. Concurrent changes keep a new revision.
public final class EventBatch {
    private struct Pending {
        let version: UUID
        let event: HangEvent
    }
    private let lock = NSLock()
    private let writer = NSLock()
    private let capacity: Int
    private var pending: [UUID: Pending] = [:]
    private var order: [UUID] = []
    private var dropped = 0

    public init(capacity: Int = 100) {
        precondition((1...10000).contains(capacity))
        self.capacity = capacity
    }

    public func record(_ event: HangEvent) {
        lock.lock()
        defer { lock.unlock() }
        if let current = pending[event.id] {
            guard current.event.accepts(event) else { return }
        } else {
            if order.count == capacity {
                pending.removeValue(forKey: order.removeFirst())
                dropped += 1
            }
            order.append(event.id)
        }
        pending[event.id] = Pending(version: UUID(), event: event)
    }

    /// Counts evictions from the pending buffer. A concurrently flushing copy may still persist.
    public var droppedEvents: Int {
        lock.lock()
        defer { lock.unlock() }
        return dropped
    }

    public func flush(to archive: EventArchive) throws {
        try flush { try archive.append(contentsOf: $0) }
    }

    func flush(write: ([HangEvent]) throws -> Void) throws {
        writer.lock()
        defer { writer.unlock() }
        lock.lock()
        let batch = order.compactMap { pending[$0] }
        lock.unlock()
        guard !batch.isEmpty else { return }
        try write(batch.map(\.event))
        lock.lock()
        for row in batch where pending[row.event.id]?.version == row.version {
            pending.removeValue(forKey: row.event.id)
        }
        order.removeAll { pending[$0] == nil }
        lock.unlock()
    }
}
