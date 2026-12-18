import Foundation
import CryptoKit
import XCTest
@testable import BeachStatus

private actor FakeFieldServer: FieldTransport {
    var sent = [UUID]()
    var deleted = [UUID]()
    var studioUp = false
    var onSend: (@Sendable () async throws -> Void)?
    func interrupt(_ f: @escaping @Sendable () async throws -> Void) { onSend = f }
    func send(_ report: FieldReport) async throws -> FieldEvidence {
        sent.append(report.id)
        try await onSend?()
        return try JSONDecoder().decode(FieldEvidence.self, from: Data(#"{"line":"Test call"}"#.utf8))
    }
    func connect() { studioUp = true }
    func archive(_ id: UUID, movie: URL) throws {
        if !studioUp { throw FieldClient.Failure.offline }
    }
    func erase(_ id: UUID) { deleted.append(id) }
    func eraseMovie(_ id: UUID) throws {
        if !studioUp { throw FieldClient.Failure.offline }
    }
}

private actor ProgressLog {
    var updates: [FieldUploadState] = []
    func record(_ state: FieldUploadState) { updates.append(state) }
    func reset() { updates = [] }
}

final class FieldReportTests: XCTestCase {
    func testVerifiedPercentageAndPrivateState() throws {
        let pending = FieldUploadState(.verifying, received: 100, total: 100)
        XCTAssertEqual(pending.percent, 99)
        XCTAssertEqual(FieldUploadState(.paused, received: 100, total: 100).percent, 99)
        XCTAssertEqual(FieldUploadState(.uploading, received: 35_651_584, total: 152_487_823).percent, 23)
        XCTAssertEqual(FieldUploadState(.preparing).percent, 0)
        XCTAssertEqual(FieldUploadState(.archived, received: 100, total: 100).percent, 100)
        let data = try JSONEncoder().encode(pending)
        XCTAssertEqual(try JSONDecoder().decode(FieldUploadState.self, from: data), pending)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(fields.keys), ["phase", "received", "total"])
    }


    func testLocalRoundTrip() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let api = env["FIELD_TEST_URL"], let studio = env["FIELD_TEST_STUDIO"],
              let key = env["FIELD_TEST_KEY"] else { throw XCTSkip("Run TestPhoneToStudio from the Go package") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = FieldJournal(root: root)
        let log = ProgressLog()
        let client = FieldClient(base: try XCTUnwrap(URL(string: api)), token: key,
                                 archiveURL: try XCTUnwrap(URL(string: studio)), archiveKey: key + "-studio") { _, update in
            await log.record(update)
        }
        try await client.check()
        let note = FieldReport(text: "Clean lines", source: .siri)
        try await journal.add(note)
        let source = root.appendingPathComponent("fixture.mov")
        try Data(repeating: 9, count: 2 * 1024 * 1024 + 257).write(to: source)
        let video = FieldReport(text: "Knee high", source: .video)
        try await journal.add(video, clip: source)
        try await journal.sync(using: client)
        let updates = await log.updates
        XCTAssertEqual(updates.map(\.phase), [.preparing, .uploading, .uploading, .verifying, .archived])
        let chunk = 2 * 1024 * 1024
        XCTAssertEqual(updates.map(\.received), [0, 0, chunk, chunk, chunk + 257])
        XCTAssertTrue(updates.dropLast().allSatisfy { $0.percent < 100 })
        XCTAssertEqual(updates.last?.percent, 100)

        // Simulate a previous run that reached the Studio but never got to finish.
        let resumeID = UUID()
        let data = try Data(contentsOf: source)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        var req = URLRequest(url: try XCTUnwrap(URL(string: studio)).appendingPathComponent(resumeID.uuidString))
        req.httpMethod = "PUT"
        req.setValue("Bearer " + key + "-studio", forHTTPHeaderField: "Authorization")
        req.setValue("0", forHTTPHeaderField: "Upload-Offset")
        req.setValue(String(data.count), forHTTPHeaderField: "Upload-Length")
        req.setValue(digest, forHTTPHeaderField: "Upload-SHA256")
        req.httpBody = data.prefix(chunk)
        let (_, response) = try await URLSession.shared.data(for: req)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        await log.reset()
        try await client.archive(resumeID, movie: source)
        let resumed = await log.updates
        XCTAssertEqual(resumed.map(\.received), [0, chunk, chunk, data.count])
        XCTAssertEqual(resumed.last?.phase, .archived)

        // Same size, wrong digest. A full byte count must not claim success.
        await log.reset()
        try Data(repeating: 8, count: data.count).write(to: source)
        do { try await client.archive(resumeID, movie: source); XCTFail() } catch {}
        let mismatch = await log.updates
        XCTAssertEqual(mismatch.map(\.phase), [.preparing, .verifying, .paused])
        XCTAssertFalse(mismatch.contains { $0.percent == 100 })
        try await client.eraseMovie(resumeID)
        let reports = try await journal.reports()
        XCTAssertEqual(reports.count, 2)
        XCTAssertTrue(reports.allSatisfy { !$0.pending && $0.evidence?.line == "Synthetic regional call" })
        var edit = note
        edit.spot = .south
        edit.note = "Some chop now"
        try await journal.edit(edit)
        try await journal.sync(using: client)
        try await journal.delete(video.id)
        try await journal.delete(note.id)
        try await journal.sync(using: client)
    }

    func testOnlyObservedFeatures() {
        let label = FieldLabels(suggesting: "Waist-high, glassy. Nice lines. Guys catching waves.")
        XCTAssertEqual(label.size, "Waist")
        XCTAssertEqual(label.surface, "Glassy")
        XCTAssertEqual(label.organization, "Organized")
        XCTAssertEqual(label.rides, "Rides seen")
        XCTAssertNil(FieldLabels(suggesting: "Not clean").surface)
        XCTAssertNil(FieldLabels(suggesting: "Nobody out").size)
        XCTAssertNil(FieldClient.studioURL(host: "malicious.ts.net@other.example"))
        XCTAssertNotNil(FieldClient.studioURL(host: "studio.test.ts.net"))
        XCTAssertEqual(FieldClient.studioURL(host: "Studio.test.ts.net:8443")?.absoluteString,
                       "https://studio.test.ts.net:8443/field-archive")
        for suffix in [":8443@other.example", ":8443/path", ":9119", ":8443\n"] {
            XCTAssertNil(FieldClient.studioURL(host: "studio.test.ts.net" + suffix))
        }
    }

    func testDurabilityAndLateAcknowledgment() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let report = FieldReport(text: "glassy", source: .siri)
        try await FieldJournal(root: root).add(report)
        let journal = FieldJournal(root: root)
        let server = FakeFieldServer()
        await server.interrupt {
            var draft = report
            draft.note = "Clean"
            try await journal.edit(draft)
        }
        try await journal.sync(using: server)
        let reports = try await journal.reports()
        XCTAssertEqual(reports.first?.original, "glassy")
        XCTAssertEqual(reports.first?.note, "Clean")
        XCTAssertEqual(reports.first?.revision, 2)
        XCTAssertEqual(reports.first?.synced, false)
        await server.interrupt { try await journal.delete(report.id) }
        try await journal.sync(using: server)
        try await journal.sync(using: server)
        let deleted = await server.deleted
        let remaining = try await journal.reports()
        XCTAssertEqual(deleted, [report.id])
        XCTAssertTrue(remaining.isEmpty)
    }

    func testMissingStudioDoesNotBlockText() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = FieldJournal(root: root)
        let clip = root.appendingPathComponent("source.mov")
        let report = FieldReport(text: "", source: .video)
        let server = FakeFieldServer()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: clip)
        try await journal.add(report, clip: clip)
        do { try await journal.sync(using: server); XCTFail() } catch {}
        let pending = try await journal.reports().first
        XCTAssertEqual(pending?.synced, true)
        XCTAssertEqual(pending?.archived, false)
        await server.connect()
        try await journal.sync(using: server)
        let saved = try await journal.reports().first
        let uploads = await server.sent
        XCTAssertEqual(uploads, [report.id])
        XCTAssertEqual(saved?.archived, true)
        XCTAssertEqual(saved?.evidence?.line, "Test call")
        try await journal.delete(report.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.movie(report.id).path))
        try await journal.sync(using: server)
        let count = try await journal.pendingDeletions()
        XCTAssertEqual(count, 0)
    }

    func testFailedWritesAndEmptyDictation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = FieldJournal(root: root)
        do { try await journal.add(FieldReport(text: " ", source: .siri)); XCTFail() } catch {}
        try Data().write(to: root)
        do { try await journal.add(FieldReport(text: "Clean", source: .siri)); XCTFail() } catch {}
    }
}
