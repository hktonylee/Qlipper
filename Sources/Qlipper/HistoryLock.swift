import LocalAuthentication

@MainActor
final class HistoryLock {
    private var unlocked = false
    private var prompting = false

    func unlock(authenticate: () async throws -> Bool = {
        try await LAContext().evaluatePolicy(.deviceOwnerAuthentication,
                                             localizedReason: "Unlock Qlipper history")
    }) async -> Bool {
        if unlocked { return true }
        guard !prompting else { return false }
        prompting = true
        defer { prompting = false }
        unlocked = (try? await authenticate()) == true
        return unlocked
    }
}
