import Testing

@Suite struct OnboardingFlowTests {
    private func created(offersTouchID: Bool = true, recoveryKey: String? = "KEY") -> OnboardingFlow {
        var flow = OnboardingFlow(offersTouchID: offersTouchID)
        flow.vaultCreated(recoveryKey: recoveryKey)
        return flow
    }

    @Test func showsEveryStepWhenTouchIDIsAvailable() {
        let flow = OnboardingFlow(offersTouchID: true)
        #expect(flow.steps == [.password, .recoveryKey, .touchID, .commandLine, .done])
        #expect(flow.step == .password)
    }

    @Test func skipsTouchIDWhenItIsNotAvailable() {
        let flow = OnboardingFlow(offersTouchID: false)
        #expect(flow.steps == [.password, .recoveryKey, .commandLine, .done])
    }

    @Test func thePasswordStepCannotBeSkipped() {
        var flow = OnboardingFlow(offersTouchID: true)
        #expect(!flow.canContinue)
        flow.advance()
        #expect(flow.step == .password)
    }

    @Test func creatingTheVaultOpensTheRecoveryKey() {
        let flow = created()
        #expect(flow.step == .recoveryKey)
        #expect(flow.position == 1)
        #expect(flow.recoveryKey == "KEY")
    }

    @Test func aMissingRecoveryKeyDropsItsStep() {
        let flow = created(recoveryKey: nil)
        #expect(flow.steps == [.password, .touchID, .commandLine, .done])
        #expect(flow.step == .touchID)
        #expect(!flow.canGoBack)
    }

    @Test func continuingNeedsTheRecoveryKeyToBeStored() {
        var flow = created()
        #expect(!flow.canContinue)
        flow.advance()
        #expect(flow.step == .recoveryKey)
        flow.recoveryKeyStored = true
        #expect(flow.canContinue)
        flow.advance()
        #expect(flow.step == .touchID)
    }

    @Test func leavingTheRecoveryKeyForgetsItAndCannotGoBackToIt() {
        var flow = created()
        flow.recoveryKeyStored = true
        flow.advance()
        #expect(flow.recoveryKey == nil)
        #expect(!flow.canGoBack)
        flow.goBack()
        #expect(flow.step == .touchID)
    }

    @Test func laterStepsGoBackAndForward() {
        var flow = created(offersTouchID: false)
        flow.recoveryKeyStored = true
        flow.advance()
        #expect(flow.step == .commandLine)
        #expect(flow.canContinue)
        flow.advance()
        #expect(flow.step == .done)
        #expect(flow.canGoBack)
        flow.goBack()
        #expect(flow.step == .commandLine)
    }

    @Test func doneIsTheLastStep() {
        var flow = created(recoveryKey: nil)
        flow.advance()
        flow.advance()
        #expect(flow.step == .done)
        flow.advance()
        #expect(flow.step == .done)
        #expect(flow.position == flow.steps.count - 1)
    }
}
