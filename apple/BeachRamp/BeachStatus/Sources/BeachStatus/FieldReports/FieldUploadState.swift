import Foundation

/// The Live Activity receives only a phase and the Studio-confirmed byte count.
/// Keep the local journal ID, credentials, spot, and observation off the Lock Screen.
public struct FieldUploadState: Codable, Hashable, Sendable {
    public enum Phase: String, Codable, Sendable {
        case preparing, uploading, verifying, paused, archived
    }

    public let phase: Phase
    public let received: Int
    public let total: Int

    public init(_ phase: Phase, received: Int = 0, total: Int = 0) {
        self.phase = phase
        self.total = max(0, total)
        self.received = min(max(0, received), self.total)
    }

    // A full partial file can still fail the digest check.
    public var percent: Int {
        if phase == .archived { return 100 }
        return total > 0 ? min(99, Int(100 * Double(received) / Double(total))) : 0
    }

    public var title: String {
        switch phase {
        case .preparing: "Preparing video"
        case .uploading: "Uploading video"
        case .verifying: "Finishing upload"
        case .paused: "Upload paused"
        case .archived: "Video archived"
        }
    }

    public var detail: String {
        switch phase {
        case .preparing: return "Connecting to the Studio"
        case .uploading:
            let sent = ByteCountFormatter.string(fromByteCount: Int64(received), countStyle: .file)
            let size = ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .file)
            return "\(sent) of \(size)"
        case .verifying: return "Waiting for Studio verification"
        case .paused: return "Open Field Reports to retry"
        case .archived: return "Verified by the Studio"
        }
    }
}

#if os(iOS)
import ActivityKit

public struct FieldUploadAttributes: ActivityAttributes {
    public typealias ContentState = FieldUploadState
    public init() {}
}
#endif
