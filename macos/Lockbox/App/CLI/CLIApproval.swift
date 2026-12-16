import AppKit

@MainActor
final class CLIApproval {
    private static let denyCooldown: TimeInterval = 30

    private var approvedCallers: Set<String> = []
    private var approvedProjects: Set<String> = []
    private var deniedUntil = Date.distantPast
    private(set) var isPrompting = false

    nonisolated init() {}

    var hasApprovedCaller: Bool {
        !approvedCallers.isEmpty
    }

    func approveCaller(_ path: String) {
        approvedCallers.insert(path)
    }

    func requireCaller(_ path: String, allowsChanges: Bool, summary: CLIRequestSummary) throws {
        if approvedCallers.contains(path) { return }
        try ask(deniedAs: .denied) {
            MacAlerts.confirmCommandLineAccess(path: path, allowsChanges: allowsChanges, summary: summary)
        }
        approvedCallers.insert(path)
    }

    func requireProject(_ project: CLIProject, summary: CLIRequestSummary) throws {
        if approvedProjects.contains(project.approvalKey) { return }
        try ask(deniedAs: .projectDenied) {
            MacAlerts.confirmProjectFile(
                directory: project.directory,
                lines: project.lines,
                environment: project.environment,
                space: project.space,
                summary: summary
            )
        }
        approvedProjects.insert(project.approvalKey)
    }

    func reset() {
        approvedCallers.removeAll()
        approvedProjects.removeAll()
        deniedUntil = .distantPast
        if isPrompting, NSApp.modalWindow != nil {
            NSApp.abortModal()
        }
    }

    private func ask(deniedAs denial: CLIFailure, _ prompt: () -> AccessChoice) throws {
        if isPrompting { throw CLIFailure.approvalPending }
        if Date() < deniedUntil { throw CLIFailure.denied }

        isPrompting = true
        let choice = prompt()
        isPrompting = false

        switch choice {
        case .allow:
            return
        case .deny:
            deniedUntil = Date().addingTimeInterval(Self.denyCooldown)
            throw denial
        case .dismissed:
            throw denial
        }
    }
}
