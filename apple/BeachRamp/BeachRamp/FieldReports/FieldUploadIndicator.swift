import ActivityKit
import BeachStatus
import SwiftUI
import UIKit

/// The journal sends one movie at a time. ActivityKit is optional and never
/// decides whether a transfer can run or whether the archive is complete.
@MainActor @Observable
final class FieldUploadIndicator {
    private(set) var reportID: UUID?
    private(set) var state: FieldUploadState?
    // Adopt an interrupted transfer once on launch. An activity we've just
    // ended can remain in Activity.activities during its dismissal delay.
    @ObservationIgnored private lazy var activity = Activity<FieldUploadAttributes>.activities.first {
        $0.activityState == .active || $0.activityState == .stale
    }
    @ObservationIgnored private var published = Date.distantPast
    @ObservationIgnored private var background = UIBackgroundTaskIdentifier.invalid
    @ObservationIgnored private var removed = Set<UUID>()
    @ObservationIgnored private var dismissed = false

    func receive(_ id: UUID, _ next: FieldUploadState) async {
        guard !removed.contains(id) else { return }
        let changed = reportID != id || state?.phase != next.phase
        if reportID != id { dismissed = false }
        reportID = id
        state = next

        if next.phase == .preparing && background == .invalid && UIApplication.shared.applicationState == .active {
            // This is a short, revocable grace period. The Studio offset
            // remains authoritative if iOS suspends the app mid-transfer.
            background = UIApplication.shared.beginBackgroundTask(withName: "Field video upload") { [weak self] in
                self?.endBackgroundTime()
            }
        }
        let done = next.phase == .archived
        defer { if done || next.phase == .paused { endBackgroundTime() } }

        if let current = activity, current.activityState == .dismissed || current.activityState == .ended {
            activity = nil
            dismissed = true
        }
        guard !dismissed else { return }
        let stale: Date? = done || next.phase == .paused ? nil : Date().addingTimeInterval(35)
        let content = ActivityContent<FieldUploadState>(state: next, staleDate: stale)
        if let active = activity {
            if done {
                activity = nil
                await active.end(content, dismissalPolicy: .after(Date().addingTimeInterval(10)))
            } else if changed || Date().timeIntervalSince(published) >= 2 {
                published = Date()
                await active.update(content)
            }
        } else if !done && next.phase != .paused && UIApplication.shared.applicationState == .active
                    && ActivityAuthorizationInfo().areActivitiesEnabled {
            activity = try? Activity.request(attributes: FieldUploadAttributes(), content: content, pushType: nil)
            published = Date()
        }
    }

    func remove(_ id: UUID) async {
        removed.insert(id)
        if reportID == id { await clear() }
    }

    func reconcile(_ reports: [FieldReport]) async {
        removed.removeAll()
        if !reports.contains(where: { $0.source == .video && !$0.archived }) {
            await clear()
        }
    }

    private func clear() async {
        state = nil
        reportID = nil
        endBackgroundTime()
        if let existing = activity {
            activity = nil
            await existing.end(nil, dismissalPolicy: .immediate)
        }
    }

    private func endBackgroundTime() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }
}
