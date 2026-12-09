import Foundation

@MainActor
final class CLIAccess: ObservableObject {
    @Published private(set) var isEnabled = UserDefaults.standard.bool(forKey: PreferenceKey.cliAccessEnabled)
    @Published private(set) var allowsChanges = UserDefaults.standard.bool(forKey: PreferenceKey.cliChangesEnabled)

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: PreferenceKey.cliAccessEnabled)
        if !enabled {
            setAllowsChanges(false)
        }
    }

    func setAllowsChanges(_ allowed: Bool) {
        allowsChanges = allowed
        UserDefaults.standard.set(allowed, forKey: PreferenceKey.cliChangesEnabled)
    }
}
