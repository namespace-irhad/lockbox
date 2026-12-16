enum OnboardingStep: CaseIterable {
    case password
    case recoveryKey
    case touchID
    case commandLine
    case done
}

struct OnboardingFlow: Equatable {
    private(set) var steps: [OnboardingStep]
    private(set) var step = OnboardingStep.password
    private(set) var recoveryKey: String?
    var recoveryKeyStored = false

    init(offersTouchID: Bool) {
        steps = OnboardingStep.allCases.filter { offersTouchID || $0 != .touchID }
    }

    var position: Int {
        steps.firstIndex(of: step) ?? 0
    }

    var canGoBack: Bool {
        position > 0 && ![.password, .recoveryKey].contains(steps[position - 1])
    }

    var canContinue: Bool {
        switch step {
        case .password: false
        case .recoveryKey: recoveryKeyStored
        case .touchID, .commandLine, .done: true
        }
    }

    mutating func vaultCreated(recoveryKey: String?) {
        guard step == .password else { return }
        self.recoveryKey = recoveryKey
        if recoveryKey == nil {
            steps.removeAll { $0 == .recoveryKey }
        }
        step = steps[1]
    }

    mutating func advance() {
        guard canContinue, step != .done else { return }
        if step == .recoveryKey {
            recoveryKey = nil
        }
        step = steps[position + 1]
    }

    mutating func goBack() {
        guard canGoBack else { return }
        step = steps[position - 1]
    }
}
