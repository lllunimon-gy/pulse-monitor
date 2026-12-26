import XCTest
@testable import Pulse

final class EventReportTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var url: URL { folder.appendingPathComponent("timeline.json") }
    private let session = UUID()

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    private func event(_ seconds: Double = 1, id: UUID = UUID(), sessionID: UUID? = nil) -> HangEvent {
        let recorder = EvidenceRecorder(sessionID: sessionID ?? session, deviceModel: "private-device")
        recorder.setPage("private-page")
        let breadcrumb = Breadcrumb(uptime: 50, category: "internal", message: "private-screen")
        return HangEvent(id: id, phase: .recovered, startedAtUptime: 50, observedAtUptime: 51 + seconds,
                         duration: seconds, endedAtUptime: 50 + seconds, breadcrumbs: [breadcrumb],
                         evidence: recorder.snapshot(since: 50), durationBasis: "observed-runloop-boundary")
    }

    func testMeasuredNearestRankAndUnknownsStaySeparate() throws {
        var records = (1...20).map { event(Double($0)) }
        records.append(event(30).updated(phase: .cancelled, time: 90, end: nil))
        records.append(event(30).updated(phase: .detected, time: 90, end: nil))
        records.append(event(30).updated(phase: .recovered, time: 90, end: nil))
        records.append(event(30).updated(phase: .recovered, time: 60, end: 90))
        let summary = EventSummary(events: records)
        XCTAssertEqual(summary.totalCount, 24)
        XCTAssertEqual(summary.measuredCount, 20)
        XCTAssertEqual(summary.unmeasuredRecoveryCount, 2)
        XCTAssertEqual(summary.cancelledCount, 1)
        XCTAssertEqual(summary.detectedCount, 1)
        XCTAssertEqual(summary.p95Milliseconds, 19000)
        XCTAssertEqual(summary.maximumMilliseconds, 20000)
        let unknown = EventSummary(events: Array(records.suffix(4)))
        XCTAssertNil(unknown.maximumMilliseconds)
        XCTAssertNil(unknown.p95Milliseconds)
    }

    func testFiltersApplyAfterCoalescingAndRespectSession() {
        let done = event(3)
        let detected = done.updated(phase: .detected, time: 51, end: nil)
        let other = event(4, sessionID: UUID())
        let rows = [other, done, detected, event(1)]
        XCTAssertTrue(EventQuery(phase: .detected).matching(rows).isEmpty)
        XCTAssertEqual(EventQuery(sessionID: session, minimumDuration: 3).matching(rows).map(\.id), [done.id])
        XCTAssertEqual(EventQuery(minimumDuration: 3).matching(rows).map(\.id), [other.id, done.id])
        XCTAssertTrue(EventQuery(minimumDuration: .nan).matching(rows).isEmpty)
    }

    func testTerminalStateSurvivesOutOfOrderBatchAndArchiveUpdates() throws {
        let done = event()
        let detected = done.updated(phase: .detected, time: 90, end: nil)
        let cancelled = done.updated(phase: .cancelled, time: 100, end: nil)
        let upper = done.updated(phase: .recovered, time: 105, end: nil)
        let archive = EventArchive(url: url)
        let batch = EventBatch()
        batch.record(done)
        batch.record(detected)
        try batch.flush(to: archive)
        try archive.append(contentsOf: [cancelled, detected, upper])
        let rows = try archive.load()
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.measuredDuration, 1)
        XCTAssertEqual(HangEvent.coalesced([cancelled, detected]).first?.phase, .cancelled)
    }

    func testWriteDoesNotBlockRecordingAndAcknowledgesOnlyItsOwnRevision() throws {
        let batch = EventBatch(capacity: 2)
        let done = event()
        batch.record(done.updated(phase: .detected, time: 50.5, end: nil))
        let additional = event(3)
        try batch.flush { records in
            XCTAssertEqual(records.map(\.phase), [.detected])
            let finished = expectation(description: "record during persistence")
            DispatchQueue.global().async {
                batch.record(done)
                batch.record(additional)
                finished.fulfill()
            }
            wait(for: [finished], timeout: 2)
        }
        let archive = EventArchive(url: url)
        try batch.flush(to: archive)
        XCTAssertEqual(try archive.load().map(\.id), [done.id, additional.id])
        XCTAssertEqual(try archive.load().first?.phase, .recovered)
    }

    func testExportHasOnlyWhitelistedNumbers() throws {
        let record = event()
        let snapshot = EventSummary(events: [record])
        try snapshot.write(to: url)
        let data = try Data(contentsOf: url)
        let output = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: NSNumber])
        XCTAssertEqual(Set(output.keys), ["schemaVersion", "totalCount", "detectedCount", "cancelledCount",
            "recoveredCount", "measuredCount", "unmeasuredRecoveryCount", "p95Milliseconds", "maximumMilliseconds"])
        XCTAssertEqual(output["p95Milliseconds"], 1000)
        let text = String(decoding: data, as: UTF8.self)
        for label in ["private-", "uptime", record.id.uuidString, session.uuidString] {
            XCTAssertFalse(text.localizedCaseInsensitiveContains(label))
        }
    }

    func testSuffixBudgetIncludesCommasBracketsAndEscaping() throws {
        let records = [event(3), event(4), event(5)]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let lastPair = try encoder.encode(Array(records.suffix(2)))
        let archive = EventArchive(url: url, limit: 3, maxBytes: lastPair.count)
        try archive.append(contentsOf: records)
        XCTAssertEqual(try Data(contentsOf: url), lastPair)
        let smaller = EventArchive(url: folder.appendingPathComponent("other"), maxBytes: lastPair.count - 1)
        try smaller.append(contentsOf: records)
        XCTAssertEqual(try smaller.load().map(\.id), [records[2].id])
    }
}

extension EventReportTests {
    func testOversizedSupersededUpdateStillPreservesOriginalArchive() throws {
        let original = event()
        let archive = EventArchive(url: url, limit: 1, maxBytes: 4096)
        try archive.append(original)
        let old = try Data(contentsOf: url)
        let crumb = Breadcrumb(uptime: 1, category: "ok", message: String(repeating: "x", count: 5000))
        let tooLarge = HangEvent(id: original.id, phase: .detected, startedAtUptime: 1, observedAtUptime: 3,
                                duration: 2, endedAtUptime: nil, breadcrumbs: [crumb], evidence: nil, durationBasis: nil)
        XCTAssertThrowsError(try archive.append(contentsOf: [tooLarge, event()]))
        XCTAssertEqual(try Data(contentsOf: url), old)
    }

    func testUnmeasuredSummaryOmitsTimeFields() throws {
        let empty = try JSONEncoder().encode(EventSummary(events: []))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: empty) as? [String: Int])
        XCTAssertEqual(fields["totalCount"], 0)
        XCTAssertNil(fields["p95Milliseconds"])
        XCTAssertNil(fields["maximumMilliseconds"])
    }
}
