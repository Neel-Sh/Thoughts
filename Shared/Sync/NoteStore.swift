import Foundation
import SwiftData

/// Where notes are kept, and whether they travel between this person's devices.
///
/// Today each device keeps its own notes. Everything is in place to carry them over iCloud later: every
/// model property has a default, relationships are optional and nothing is marked unique, which is what
/// CloudKit asks for. The Mac and the phone already share a bundle identifier, so they would share a store.
///
/// To link the Mac and the phone:
/// 1. Give both targets the iCloud capability with CloudKit and the container named in `SyncMode.iCloud`.
///    The phone also needs Background Modes › Remote notifications.
/// 2. Open the store with `NoteStore.makeContainer()` on the phone too. It uses the same file as
///    `.modelContainer(for:)`, so notes already on the phone stay.
/// 3. Change `NoteStore.mode` to `.iCloud`. Notes already on each device upload the first time.
/// 4. Show `SyncMonitor.state` somewhere quiet, such as Settings.
/// 5. Before shipping, deploy the CloudKit schema to production from the CloudKit console.
///
/// What to check once two devices write to the same notes:
/// - Each note is analyzed where it was written. A device only analyzes notes that arrive without an
///   embedding, so loose ends aren't found twice. `NoteStore.needsReading` is that rule.
/// - Embeddings are compared only when they came from the same embedder (`Embedding.kind`), so a note read
///   on one device never gives wrong matches on another. It simply isn't matched by meaning there.
/// - Today's resurfaced note and the answer about cloud permission stay per device, in `UserDefaults`.
/// - The chat history is a model too, so it would sync. Leave `ChatMessage` out of `NoteStore.synced` and
///   give it a second, local configuration if each device should keep its own chat.
nonisolated enum SyncMode: Sendable, Equatable {
    /// Notes stay on the device they were written on.
    case thisDevice
    /// Notes are kept in the person's private iCloud database.
    case iCloud(container: String)

    static let iCloudContainer = "iCloud.com.neelsharma.Thoughts"
}

enum NoteStore {
    /// The one switch. See the steps above before changing it.
    static let mode = SyncMode.thisDevice

    static let models: [any PersistentModel.Type] = [Note.self, Attachment.self, ActionItem.self, ChatMessage.self, Chat.self]

    static func makeContainer(mode: SyncMode = NoteStore.mode, inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(models)
        let database: ModelConfiguration.CloudKitDatabase = switch mode {
        case .thisDevice: .none
        case .iCloud(let container): .private(container)
        }
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory, cloudKitDatabase: database)
        return try ModelContainer(for: schema, configurations: configuration)
    }

    /// Notes that no device has analyzed yet. With sync on, a note that arrives already read is left alone.
    static var needsReading: FetchDescriptor<Note> {
        FetchDescriptor<Note>(predicate: #Predicate { $0.embeddingKind == nil })
    }
}
