import Foundation
import CryptoKit

/// Separate credentials and destinations. Only the Studio ever sees video.
public final class FieldClient: NSObject, FieldTransport, URLSessionTaskDelegate {
    public enum Failure: Error { case unauthorized, offline, invalid, studio, conflict }
    public typealias ProgressHandler = @Sendable (UUID, FieldUploadState) async -> Void
    private let progress: ProgressHandler?
    private let base: URL
    private let token: String
    private let archiveURL: URL?
    private let archiveKey: String
    private let session: URLSession

    public init(base: URL, token: String, archiveURL: URL? = nil, archiveKey: String = "",
                progress: ProgressHandler? = nil) {
        self.progress = progress
        self.base = base
        self.token = token
        self.archiveURL = archiveURL
        self.archiveKey = archiveKey
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 12
        self.session = URLSession(configuration: config)
    }

    public static func studioURL(host: String) -> URL? {
        let lower = host.lowercased()
        // Allow a dedicated HTTPS listener when another app owns the Studio's port 443.
        guard lower.range(of: #"\A[a-z0-9-]+(?:\.[a-z0-9-]+)+\.ts\.net(?::8443)?\z"#, options: .regularExpression) != nil
        else { return nil }
        return URL(string: "https://" + lower + "/field-archive")
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask,
                           willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest,
                           completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    private func request(_ url: URL, key: String, method: String) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        return req
    }

    private func run(_ req: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: req, delegate: self)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200, 201, 204: return data
        case 401, 403: throw Failure.unauthorized
        case 409, 410: throw Failure.conflict
        default: throw Failure.offline
        }
    }

    public func check() async throws {
        let data = try await run(request(base.appendingPathComponent("check"), key: token, method: "GET"))
        guard String(decoding: data, as: UTF8.self) == "field-reports-v1" else { throw Failure.invalid }
    }

    public func send(_ report: FieldReport) async throws -> FieldEvidence {
        var req = request(base.appendingPathComponent(report.id.uuidString), key: token, method: "PUT")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try report.uploadBody()
        return try JSONDecoder().decode(FieldEvidence.self, from: await run(req))
    }

    public func erase(_ id: UUID) async throws {
        _ = try await run(request(base.appendingPathComponent(id.uuidString), key: token, method: "DELETE"))
    }

    private func studio(_ id: UUID, _ method: String) throws -> URLRequest {
        guard let archiveURL, !archiveKey.isEmpty else { throw Failure.studio }
        return request(archiveURL.appendingPathComponent(id.uuidString), key: archiveKey, method: method)
    }

    public func eraseMovie(_ id: UUID) async throws {
        // Enrollment permits adding a host later but never unsetting one.
        // With no host provisioned a clip cannot have left this phone.
        if archiveURL == nil && archiveKey.isEmpty { return }
        _ = try await run(studio(id, "DELETE"))
    }

    private struct Progress: Decodable {
        var offset: Int
        var checksum: String?
    }

    public func archive(_ id: UUID, movie: URL) async throws {
        guard archiveURL != nil, !archiveKey.isEmpty else { throw Failure.studio }
        var received = 0
        var total = 0
        await progress?(id, FieldUploadState(.preparing))
        do {
            let fh = try FileHandle(forReadingFrom: movie)
            defer { try? fh.close() }
            var hash = SHA256()
            let chunk = 2 * 1024 * 1024
            while let data = try fh.read(upToCount: chunk), !data.isEmpty {
                try Task.checkCancellation()
                hash.update(data: data)
            }
            total = try Int(fh.offset())
            let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
            var status = try JSONDecoder().decode(Progress.self, from: await run(studio(id, "GET")))
            guard status.offset >= 0 && status.offset <= total else { throw Failure.invalid }
            received = status.offset
            await progress?(id, FieldUploadState(received == total ? .verifying : .uploading,
                                                 received: received, total: total))
            try fh.seek(toOffset: UInt64(status.offset))
            // A receiver restart between fsync and rename leaves a full
            // partial file. Send an empty final PUT to verify and promote it.
            while status.offset < total || status.checksum == nil {
                try Task.checkCancellation()
                let part = try fh.read(upToCount: chunk) ?? Data()
                guard !part.isEmpty || status.offset == total else { throw Failure.invalid }
                if status.offset + part.count == total && status.offset < total {
                    await progress?(id, FieldUploadState(.verifying, received: received, total: total))
                }
                var req = try studio(id, "PUT")
                req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                req.setValue(String(status.offset), forHTTPHeaderField: "Upload-Offset")
                req.setValue(String(total), forHTTPHeaderField: "Upload-Length")
                req.setValue(digest, forHTTPHeaderField: "Upload-SHA256")
                req.httpBody = part
                let next = try JSONDecoder().decode(Progress.self, from: await run(req))
                guard next.offset == status.offset + part.count,
                      !part.isEmpty || next.checksum != nil else { throw Failure.invalid }
                status = next
                received = next.offset
                if received < total {
                    await progress?(id, FieldUploadState(.uploading, received: received, total: total))
                }
            }
            guard status.checksum == digest else { throw Failure.invalid }
            await progress?(id, FieldUploadState(.archived, received: total, total: total))
        } catch {
            await progress?(id, FieldUploadState(.paused, received: received, total: total))
            if error is CancellationError { throw CancellationError() }
            throw Failure.studio
        }
    }
}
