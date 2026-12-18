import Foundation
import FoundationModels
import Observation

/// Who answers and who speaks. These are set on the backend, not in the app; the app only asks for them.
///
/// The one thing kept here is permission: notes never leave the device until the person has agreed.
@Observable
final class AssistantSettings {
    private static let cacheKey = "cloudSettings"
    private static let permissionKey = "allowsOpenAI"
    private let defaults = UserDefaults.standard

    /// The last settings the backend gave us, kept so the app works the same offline.
    private var cloud: Cloud.Settings?

    /// Nil until the person has been asked.
    private(set) var allowsCloud: Bool?

    init() {
        Cloud.connect()
        cloud = defaults.data(forKey: Self.cacheKey).flatMap { try? JSONDecoder().decode(Cloud.Settings.self, from: $0) }
        allowsCloud = defaults.object(forKey: Self.permissionKey) as? Bool
    }

    /// Returns false when the backend couldn't be asked.
    @discardableResult
    func refresh() async -> Bool {
        guard Cloud.isConnected, let latest = try? await Cloud.settings() else { return false }
        guard latest != cloud else { return true }
        cloud = latest
        defaults.set(try? JSONEncoder().encode(latest), forKey: Self.cacheKey)
        return true
    }

    /// The backend is set to answer with a cloud model. An unknown value from a newer backend means no.
    var offersCloud: Bool { Cloud.isConnected && cloud?.assistant == "openai" }

    var needsPermission: Bool { offersCloud && allowsCloud == nil }

    func setAllowsCloud(_ isAllowed: Bool) {
        allowsCloud = isAllowed
        defaults.set(isAllowed, forKey: Self.permissionKey)
    }

    private var usesCloud: Bool { offersCloud && allowsCloud == true }

    /// The provider to use now. Without Apple's model, on-device falls back to quoting notes.
    var provider: any AssistantProvider {
        if usesCloud { return CloudProvider() }
        return OnDeviceProvider.availability == .available ? OnDeviceProvider() : RecallProvider()
    }

    /// Shown under replies so it is always clear who wrote them.
    var activeName: String {
        if usesCloud { return "OpenAI" }
        return OnDeviceProvider.availability == .available ? String(localized: "On device") : String(localized: "Quoted from your notes")
    }

    /// Talk mode is a live conversation with OpenAI. Otherwise questions are answered one at a time by `provider`
    /// and read aloud by `makeVoice()`.
    var usesLiveVoice: Bool {
        #if DEBUG
        if Cloud.voiceStandIn != nil { return true }
        #endif
        return usesCloud && cloud?.voice == "openai"
    }

    /// Reads replies aloud when there's no live voice.
    func makeVoice() -> any SpeakingVoice { SystemVoice() }
}
