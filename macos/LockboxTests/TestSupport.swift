// Test-target stand-in for the app's AppState.
//
// PasswordStrength.swift (compiled directly into this test bundle) references
// AppState.minimumPasswordLength from its meter view. The real AppState would
// drag the whole app object graph into the test build, so the test target
// provides just the members it needs.

import Foundation

enum AppState {
    static let minimumPasswordLength = 15

    static var minimumPasswordMessage: String {
        String(localized: "Use at least \(minimumPasswordLength) characters.")
    }
}
