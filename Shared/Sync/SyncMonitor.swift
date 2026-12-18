import CoreData
import Foundation
import Observation

/// Reports what iCloud is doing, for a quiet line in Settings. It does nothing while notes stay on the device.
///
/// SwiftData syncs through Core Data's CloudKit container, which announces each import and export.
@Observable
final class SyncMonitor {
    enum State: Equatable {
        /// Notes stay on this device.
        case off
        case upToDate(Date?)
        case syncing
        case failed(String)
    }

    private(set) var state: State = .off
    @ObservationIgnored private var events: Task<Void, Never>?

    init(mode: SyncMode = NoteStore.mode) {
        guard mode != .thisDevice else { return }
        state = .upToDate(nil)
        events = Task { [weak self] in
            let name = NSPersistentCloudKitContainer.eventChangedNotification
            let key = NSPersistentCloudKitContainer.eventNotificationUserInfoKey
            let changes = NotificationCenter.default.notifications(named: name).compactMap { notification in
                (notification.userInfo?[key] as? NSPersistentCloudKitContainer.Event).map(Change.init)
            }
            for await change in changes {
                guard let self else { return }
                if let problem = change.problem {
                    self.state = .failed(problem)
                } else {
                    self.state = change.finished.map { .upToDate($0) } ?? .syncing
                }
            }
        }
    }

    deinit { events?.cancel() }

    /// The parts of an event that can cross from the notification's thread.
    private struct Change: Sendable {
        var finished: Date?
        var problem: String?

        nonisolated init(_ event: NSPersistentCloudKitContainer.Event) {
            finished = event.endDate
            problem = event.error?.localizedDescription
        }
    }
}
