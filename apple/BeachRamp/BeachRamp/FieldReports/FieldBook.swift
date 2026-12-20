import SwiftUI
import AppIntents
import BackgroundTasks
import BeachStatus

/// The owner activates this on a single phone using beachinfo://field-reports.
/// Never accept keys, destinations, reports or commands from deep links.
@MainActor @Observable
final class FieldBook {
    static let shared = FieldBook()
    static let refreshID = "com.donwb.BeachRampTV.field-sync"
    private let account = "field-reports-owner-v1"
    private(set) var enrolled = false
    private(set) var reports: [FieldReport] = []
    private(set) var deleting = 0
    private(set) var busy = false
    private var syncRequested = false
    var issue: String?
    var presented = false
    var setup = false
    let journal: FieldJournal
    let upload = FieldUploadIndicator()

    #if DEBUG
    static var demo: Bool { ProcessInfo.processInfo.arguments.contains("--field-demo") }
    #else
    static let demo = false
    #endif

    private struct Settings: Codable {
        let key: String
        let host: String
        let mediaKey: String
        func client(progress: FieldClient.ProgressHandler? = nil) -> FieldClient {
            FieldClient(base: URL(string: "https://beach.donwb.com/api/v2/field-reports")!,
                        token: key, archiveURL: FieldClient.studioURL(host: host), archiveKey: mediaKey,
                        progress: progress)
        }
    }

    private var credentials: Settings? {
        guard !Self.demo, let stored = KeychainStore.read(account: account) else { return nil }
        return try? JSONDecoder().decode(Settings.self, from: Data(stored.utf8))
    }

    init() {
        let name = Self.demo ? "DemoFieldReports" : "FieldReports"
        let folder = URL.applicationSupportDirectory.appendingPathComponent(name, isDirectory: true)
        journal = FieldJournal(root: folder)
        enrolled = Self.demo || credentials != nil
    }

    var host: String { credentials?.host ?? "" }

    func enroll(key: String, host: String, mediaKey: String) async throws {
        let current = credentials
        let token = key.isEmpty ? current?.key ?? "" : key
        let media = mediaKey.isEmpty ? current?.mediaKey ?? "" : mediaKey
        guard token.count >= 32,
              (host.isEmpty && media.isEmpty) ||
              (FieldClient.studioURL(host: host) != nil && media.count >= 32 && token != media)
        else { throw FieldClient.Failure.invalid }
        // Never forward an existing secret to a newly typed destination.
        if let current, !current.host.isEmpty && current.host != host { throw FieldClient.Failure.invalid }
        let settings = Settings(key: token, host: host, mediaKey: media)
        try await settings.client().check()
        try KeychainStore.write(String(decoding: JSONEncoder().encode(settings), as: UTF8.self), account: account)
        enrolled = true
        setup = false
        syncSoon()
    }

    func load() async {
        do {
            reports = try await journal.reports()
            deleting = try await journal.pendingDeletions()
        } catch { issue = "Couldn’t read the journal. Unlock your phone and try again." }
    }

    func activate() async {
        enrolled = Self.demo || credentials != nil
        guard enrolled else { return }
        await load()
        #if DEBUG
        if Self.demo {
            if reports.isEmpty {
                let sample = FieldReport(observedAt: Date().addingTimeInterval(-600),
                                         text: "Waist high. Clean lines coming in, a few guys catching waves.",
                                         source: .siri)
                try? await journal.add(sample)
                try? await journal.sync(using: SampleCalls())
                await load()
            }
            presented = true
            return
        }
        #endif
        if !busy { await upload.reconcile(reports) }
        if deleting > 0 || reports.contains(where: \.pending) { syncSoon() }
    }

    private func schedule() {
        guard !Self.demo else { return }
        let request = BGProcessingTaskRequest(identifier: Self.refreshID)
        request.requiresNetworkConnectivity = true
        try? BGTaskScheduler.shared.submit(request)
    }

    func syncSoon() {
        schedule()
        Task { await sync() }
    }

    func sync() async {
        if busy {
            syncRequested = true
            return
        }
        guard let credentials else { return }
        let client = credentials.client { [upload] id, progress in
            await upload.receive(id, progress)
        }
        busy = true
        defer {
            busy = false
            if syncRequested {
                syncRequested = false
                syncSoon()
            }
        }
        issue = nil
        do {
            try await journal.sync(using: client)
        } catch FieldClient.Failure.unauthorized {
            issue = "Report access expired. Update your private key in Settings."
        } catch FieldClient.Failure.studio {
            issue = host.isEmpty ? "Connect the Studio in Settings to archive clips." :
                "Video transfer pending. Check the Studio and Tailscale."
        } catch FieldClient.Failure.conflict {
            issue = "A report changed on the server. Check the journal before retrying."
        } catch {
            issue = "Sync paused. Changes are saved on this phone."
        }
        await load()
        await upload.reconcile(reports)
        if deleting > 0 || reports.contains(where: \.pending) { schedule() }
        else { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshID) }
    }

    func save(_ report: FieldReport, clip: URL? = nil, editing: Bool = false) async throws {
        guard enrolled else { throw FieldJournal.Failure.unavailable }
        if editing { try await journal.edit(report) }
        else { try await journal.add(report, clip: clip) }
        syncSoon()
        await load()
    }

    func remove(_ report: FieldReport) async throws {
        try await journal.delete(report.id)
        await upload.remove(report.id)
        syncSoon()
        await load()
    }
}

struct LogSurfObservationIntent: AppIntent {
    static let title: LocalizedStringResource = "Log a surf observation"
    static let description = IntentDescription("Record a private surf observation at Flagler Avenue.")
    static let openAppWhenRun = false

    @Parameter(title: "Observation", requestValueDialog: "What are you seeing at Flagler?")
    var observation: String

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$observation)") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let book = FieldBook.shared
        guard book.enrolled else { return .result(dialog: "Set up Field Reports on your iPhone first.") }
        let text = observation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .result(dialog: "I didn’t catch that. Nothing saved.") }
        try Task.checkCancellation()
        do {
            try await book.save(FieldReport(text: text, source: .siri))
            return .result(dialog: "Saved your Flagler report on this phone.")
        } catch {
            return .result(dialog: "I couldn’t save that report. Try again on your phone.")
        }
    }
}

#if DEBUG
private struct SampleCalls: FieldTransport {
    func send(_ report: FieldReport) async throws -> FieldEvidence {
        let issued = report.observedAt.addingTimeInterval(-240).ISO8601Format()
        return try JSONDecoder().decode(FieldEvidence.self, from: Data("""
        {"line":"Knee-high. Bring the log. Leave the ego.","station":"41113","waveFt":2.1,"periodS":11,
         "windMph":4,"windDir":"W","tideFt":2.3,"issuedAt":"\(issued)","snapshotAt":"\(issued)"}
        """.utf8))
    }
    func erase(_ id: UUID) async throws {}
    func archive(_ id: UUID, movie: URL) async throws { throw FieldClient.Failure.studio }
    func eraseMovie(_ id: UUID) async throws {}
}
#endif
