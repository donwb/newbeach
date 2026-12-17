import Foundation

public protocol FieldTransport: Sendable {
    func send(_ report: FieldReport) async throws -> FieldEvidence
    func erase(_ id: UUID) async throws
    func archive(_ id: UUID, movie: URL) async throws
    func eraseMovie(_ id: UUID) async throws
}

/// Single writer for the app and its in-process App Intents. Each record is
/// replaced atomically. No network round trip is needed to add a new note.
public actor FieldJournal {
    public enum Failure: Error { case invalid, changed, unavailable }
    private struct Entry: Codable {
        var report: FieldReport?
        // A tombstone retains no transcript. Even if a PUT was in flight
        // when deleted, both remote stores will reject subsequent replays.
        var eraseMovie: Bool = false
        var erasedRemote = false
    }

    public nonisolated let root: URL
    private let files = FileManager.default
    private var syncing = false
    private var repeatSync = false
    public init(root: URL) { self.root = root }

    public nonisolated func movie(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString + ".mov")
    }

    private func file(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString + ".json")
    }

    private func load(_ id: UUID) throws -> Entry {
        try JSONDecoder().decode(Entry.self, from: Data(contentsOf: file(id)))
    }

    private func persist(_ entry: Entry, id: UUID) throws {
        let data = try JSONEncoder().encode(entry)
        #if os(iOS)
        try data.write(to: file(id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: file(id), options: .atomic)
        #endif
    }

    private func prepare() throws {
        var directory = root
        try files.createDirectory(at: directory, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        #if os(iOS)
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try directory.setResourceValues(options)
        #endif
    }

    private func entries() throws -> [UUID] {
        try prepare()
        return try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
    }

    public func reports() throws -> [FieldReport] {
        try entries().compactMap { try load($0).report }.sorted { $0.observedAt > $1.observedAt }
    }

    public func pendingDeletions() throws -> Int {
        try entries().filter { try load($0).report == nil }.count
    }

    private func validate(_ report: FieldReport) throws {
        guard report.note.utf8.count <= 8192, report.original.utf8.count <= 8192,
              report.source == .video || !report.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw Failure.invalid }
    }

    public func add(_ report: FieldReport, clip: URL? = nil) throws {
        try validate(report)
        try prepare()
        guard (clip != nil) == (report.source == .video), !files.fileExists(atPath: file(report.id).path)
        else { throw Failure.invalid }
        let destination = movie(report.id)
        if let clip {
            let bytes = try clip.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard bytes > 0, bytes <= 256 * 1024 * 1024 else { throw Failure.invalid }
            try files.copyItem(at: clip, to: destination)
        }
        do {
            #if os(iOS)
            if clip != nil {
                try files.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                        ofItemAtPath: destination.path)
            }
            #endif
            try persist(Entry(report: report), id: report.id)
        } catch {
            if clip != nil { try? files.removeItem(at: destination) }
            throw error
        }
    }

    public func edit(_ draft: FieldReport) throws {
        try validate(draft)
        guard var original = try load(draft.id).report, original.revision == draft.revision
        else { throw Failure.changed }
        original.note = draft.note
        original.labels = draft.labels
        original.spot = draft.spot
        original.confirmed = draft.confirmed
        original.revision += 1
        original.synced = false
        try persist(Entry(report: original), id: draft.id)
    }

    public func delete(_ id: UUID) throws {
        guard let report = try load(id).report else { return }
        try persist(Entry(report: nil, eraseMovie: report.source == .video), id: id)
        try removeLocalMovie(id)
    }

    private func removeLocalMovie(_ id: UUID) throws {
        if files.fileExists(atPath: movie(id).path) { try files.removeItem(at: movie(id)) }
    }

    /// Text and remote erasure take priority over bulk transfers. Re-read
    /// after awaits so an edit or deletion always wins over a late response.
    public func sync(using transport: any FieldTransport) async throws {
        guard !syncing else { repeatSync = true; return }
        syncing = true
        defer { syncing = false }
        repeat {
            repeatSync = false
            var failure: Error?
            let ids = try entries()
            for id in ids {
                try Task.checkCancellation()
                do {
                    var entry = try load(id)
                    if var report = entry.report {
                        guard !report.synced else { continue }
                        let evidence = try await transport.send(report)
                        guard try load(id).report?.revision == report.revision else { continue }
                        report.evidence = evidence
                        report.synced = true
                        try persist(Entry(report: report), id: id)
                    } else {
                        try removeLocalMovie(id)
                        if !entry.erasedRemote {
                            try await transport.erase(id)
                            entry.erasedRemote = true
                            try persist(entry, id: id)
                        }
                        if entry.eraseMovie { try await transport.eraseMovie(id) }
                        try files.removeItem(at: file(id))
                    }
                } catch { failure = error }
            }
            for id in ids where files.fileExists(atPath: movie(id).path) {
                try Task.checkCancellation()
                do {
                    guard let report = try load(id).report, report.synced, !report.archived else { continue }
                    try await transport.archive(id, movie: movie(id))
                    guard var current = try load(id).report else { continue }
                    current.archived = true
                    try persist(Entry(report: current), id: id)
                    // Keep a playable copy for review. Removal is always explicit.
                } catch { failure = error; break }
            }
            if let failure, !repeatSync { throw failure }
        } while repeatSync
    }
}
