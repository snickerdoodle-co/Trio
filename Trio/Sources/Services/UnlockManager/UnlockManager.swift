import Combine
import LocalAuthentication
import Swinject

protocol UnlockManager {
    func unlock() async throws -> Bool
}

final class BaseUnlockManager: UnlockManager {
    private let resolver: Resolver?

    init(resolver: Resolver? = nil) {
        self.resolver = resolver
    }

    @MainActor func unlock() async throws -> Bool {
        // Settings › Treatments › Bolus Calculator › Require Face ID or Touch ID: off, no check
        if let settings = resolver?.resolve(SettingsManager.self)?.settings, !settings.requireBolusAuthentication {
            return true
        }
        let context = LAContext()
        let reason = "We need to make sure you are the owner of the device."

        do {
            _ = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            return true
        } catch {
            throw error
        }
    }
}
