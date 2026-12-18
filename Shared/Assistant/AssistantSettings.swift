import Foundation
import FoundationModels
import Observation

/// Who answers and who speaks. These are set on the backend, not in the app; the app only asks for them.
///
/// Answers come from the device unless someone has entered an access code for OpenAI, which the backend checks.
/// The other thing kept here is permission: notes never leave the device until the person has agreed.
@Observable
final class AssistantSettings {
    private static let cacheKey = "cloudSettings"
    private static let permissionKey = "allowsOpenAI"
    private let defaults = UserDefaults.standard

    /// The last settings the backend gave us, kept so the app works the same offline.
    private var cloud: Cloud.Settings?

    /// Nil until the person has been asked.
    private(set) var allowsCloud: Bool?

    /// Someone has entered a code that worked. The backend has the last word on whether it still does.
    private(set) var hasAccessCode = Cloud.accessCode != nil

    init() {
        Cloud.connect()
        cloud = defaults.data(forKey: Self.cacheKey).flatMap { try? JSONDecoder().decode(Cloud.Settings.self, from: $0) }
        allowsCloud = defaults.object(forKey: Self.permissionKey) as? Bool
    }

    /// Returns false when the backend couldn't be asked.
    @discardableResult
    func refresh() async -> Bool {
        guard Cloud.isConnected, let latest = try? await Cloud.settings(code: Cloud.accessCode) else { return false }
        keep(latest)
        return true
    }

    private func keep(_ latest: Cloud.Settings?) {
        guard latest != cloud else { return }
        cloud = latest
        defaults.set(latest.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.cacheKey)
    }

    // MARK: Access code

    enum UnlockResult { case unlocked, wrongCode, unreachable }

    /// False in a build without a backend, where there is nothing to unlock.
    var canUnlock: Bool { Cloud.isConnected }

    /// Asks the backend whether a code is a working one, and keeps it if so.
    /// Entering a code is also the yes to sending notes out, which the screen that asks for it explains.
    func unlock(with entry: String) async -> UnlockResult {
        let code = entry.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard Cloud.isConnected, let latest = try? await Cloud.settings(code: code) else { return .unreachable }
        guard latest.unlocked == true else { return .wrongCode }
        Cloud.accessCode = code
        hasAccessCode = true
        keep(latest)
        setAllowsCloud(true)
        return .unlocked
    }

    /// Back to answering on the device.
    func removeAccessCode() {
        Cloud.accessCode = nil
        hasAccessCode = false
        keep(nil)
    }

    /// The backend is set to answer with a cloud model and this person's code unlocks it.
    /// An unknown value from a newer backend means no.
    var offersCloud: Bool { Cloud.isConnected && hasAccessCode && cloud?.assistant == "openai" }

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
