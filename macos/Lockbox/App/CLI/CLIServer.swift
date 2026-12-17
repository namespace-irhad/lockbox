import Combine
import Foundation

final class CLIServer {
    private static let requestLimit = 1 << 20
    private static let ioTimeout: TimeInterval = 5
    private static let connectionLimit = 8

    private let appState: AppState
    private let unlockWait: CLIUnlockWait
    private let acceptQueue = DispatchQueue(label: "app.lockbox.cli.accept", qos: .userInitiated)
    private let connections = DispatchQueue(
        label: "app.lockbox.cli.connections",
        qos: .userInitiated,
        attributes: .concurrent
    )
    private let freeConnections = DispatchSemaphore(value: connectionLimit)
    private let vaultWork = DispatchQueue(label: "app.lockbox.cli.vault", qos: .userInitiated)
    private var listener: DispatchSourceRead?
    private var observers: Set<AnyCancellable> = []

    @MainActor
    init(appState: AppState, unlockPrompt: CLIUnlockWait.Prompt) {
        self.appState = appState
        unlockWait = CLIUnlockWait(prompt: unlockPrompt)
        appState.cliAccess.$isEnabled
            .sink { enabled in
                if !enabled {
                    appState.cliApproval.reset()
                }
            }
            .store(in: &observers)
        appState.cliAccess.$allowsChanges
            .removeDuplicates()
            .dropFirst()
            .sink { _ in
                appState.cliApproval.reset()
            }
            .store(in: &observers)
        appState.security.stageChanged
            .sink { [unlockWait] stage in
                if stage == .unlocked {
                    unlockWait.unlocked(
                        approvingPromptCaller: appState.cliApproval.approveCaller,
                        keepingUnlocked: appState.pauseIdleLock
                    )
                } else {
                    appState.cliApproval.reset()
                    appState.cliAccessLog.clear()
                }
            }
            .store(in: &observers)
        start()
    }

    deinit {
        stop()
    }

    func stop() {
        guard let listener else { return }
        listener.cancel()
        self.listener = nil
        unlink(AppPaths.cliSocket.path)
    }

    private func start() {
        guard listener == nil, let socket = Self.listen(at: AppPaths.cliSocket.path) else { return }
        let listener = DispatchSource.makeReadSource(fileDescriptor: socket, queue: acceptQueue)
        listener.setEventHandler { [weak self] in
            self?.accept(from: socket)
        }
        listener.setCancelHandler {
            close(socket)
        }
        listener.resume()
        self.listener = listener
    }

    private static func listen(at path: String) -> Int32? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = path.utf8CString
        guard pathBytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            pathBytes.withUnsafeBytes { buffer.copyMemory(from: $0) }
        }

        let socket = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard socket >= 0 else { return nil }
        unlink(path)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(socket, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, chmod(path, 0o600) == 0, Darwin.listen(socket, 4) == 0 else {
            close(socket)
            unlink(path)
            return nil
        }
        return socket
    }

    private func accept(from socket: Int32) {
        let client = Darwin.accept(socket, nil, nil)
        guard client >= 0 else { return }
        guard CLIPeer.isSameUser(client) else {
            close(client)
            return
        }
        Self.prepareForReply(client)
        guard freeConnections.wait(timeout: .now()) == .success else {
            Self.send(CLIFailure.busy.response, to: client)
            close(client)
            return
        }
        let peer = CLIPeer.executablePath(client)
        connections.async { [weak self, freeConnections] in
            if let self {
                Self.send(response(to: client, peer: peer), to: client)
            }
            close(client)
            freeConnections.signal()
        }
    }

    private static func prepareForReply(_ client: Int32) {
        var on: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: Int(ioTimeout), tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }

    private static func send(_ response: [String: Any], to client: Int32) {
        var reply = (try? JSONSerialization.data(withJSONObject: response)) ?? Data()
        reply.append(0x0A)
        reply.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let written = write(client, bytes.baseAddress! + offset, bytes.count - offset)
                guard written > 0 else { return }
                offset += written
            }
        }
    }

    private func response(to client: Int32, peer: String?) -> [String: Any] {
        do {
            try DispatchQueue.main.sync {
                try requireEnabled()
            }
            let request = try CLIRequest(Self.readLine(from: client))
            guard let peer else { throw CLIFailure.denied }
            try DispatchQueue.main.sync {
                try requireAllowed(request.command)
            }
            let summary = request.summary(requester: (peer as NSString).lastPathComponent)
            try waitForUnlock(for: summary, caller: peer)
            let vault = try DispatchQueue.main.sync {
                try authorize(request, peer: peer, summary: summary)
            }
            let reply = try vaultWork.sync {
                try request.run(on: vault)
            }
            let titles = reply.titles
            DispatchQueue.main.async { [appState] in
                guard appState.security.stage == .unlocked else { return }
                appState.cliAccessLog.record(request.command, titles: titles, reason: summary.reason)
                if request.command.changesVault {
                    try? appState.library.reload()
                }
            }
            return reply.body.merging(["ok": true]) { $1 }
        } catch let failure as CLIFailure {
            return failure.response
        } catch VaultError.Locked {
            return CLIFailure.locked.response
        } catch VaultError.Conflict {
            return CLIFailure.changed.response
        } catch VaultError.InvalidInput(let reason), VaultError.InvalidState(let reason) {
            return CLIFailure.failed(reason: reason).response
        } catch {
            return CLIFailure.failed(reason: nil).response
        }
    }

    @MainActor
    private func requireEnabled() throws {
        guard appState.cliAccess.isEnabled else { throw CLIFailure.disabled }
    }

    @MainActor
    private func requireAllowed(_ command: CLICommand) throws {
        try requireEnabled()
        if command.changesVault, !appState.cliAccess.allowsChanges {
            throw CLIFailure.changesDisabled
        }
    }

    private func waitForUnlock(for summary: CLIRequestSummary, caller: String) throws {
        let answered = DispatchSemaphore(value: 0)
        var outcome = CLIUnlockWait.Outcome.unlocked
        let isWaiting = DispatchQueue.main.sync {
            guard appState.security.stage == .locked else { return false }
            var summary = summary
            summary.grant = CLIRequestSummary.grantLine(path: caller, allowsChanges: appState.cliAccess.allowsChanges)
            summary.caller = caller
            unlockWait.wait(for: summary) {
                outcome = $0
                answered.signal()
            }
            return true
        }
        guard isWaiting else { return }
        answered.wait()
        switch outcome {
        case .unlocked: return
        case .dismissed: throw CLIFailure.locked
        case .timedOut: throw CLIFailure.unlockTimedOut
        }
    }

    @MainActor
    private func authorize(_ request: CLIRequest, peer: String, summary: CLIRequestSummary) throws -> Vault {
        try requireAllowed(request.command)
        try requireUnlocked()
        try appState.cliApproval.requireCaller(
            peer,
            allowsChanges: appState.cliAccess.allowsChanges,
            summary: summary
        )
        if let project = request.project {
            try requireUnlocked()
            try appState.cliApproval.requireProject(project, summary: summary)
        }
        return try requireUnlocked()
    }

    @MainActor
    @discardableResult
    private func requireUnlocked() throws -> Vault {
        guard appState.security.stage == .unlocked, let vault = appState.session.vault else {
            throw CLIFailure.locked
        }
        return vault
    }

    private static func readLine(from client: Int32) throws -> Data {
        let deadline = Date().addingTimeInterval(ioTimeout)
        var line = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            var waiting = pollfd(fd: client, events: Int16(POLLIN), revents: 0)
            let remaining = Int32(deadline.timeIntervalSinceNow * 1000)
            guard remaining > 0, poll(&waiting, 1, remaining) > 0 else { throw CLIFailure.badRequest }
            let count = read(client, &chunk, chunk.count)
            guard count > 0 else { throw CLIFailure.badRequest }
            let end = chunk[..<count].firstIndex(of: 0x0A)
            if line.count <= requestLimit {
                line.append(contentsOf: chunk[..<(end ?? count)])
            }
            if end != nil { break }
        }
        guard line.count <= requestLimit else { throw CLIFailure.tooLarge }
        return line
    }
}
