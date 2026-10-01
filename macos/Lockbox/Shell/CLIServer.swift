import AppKit
import Combine
import Foundation

final class CLIServer {
    static let enabledKey = "cliAccessEnabled"
    private static let approvalTimeout: DispatchTimeInterval = .seconds(120)

    private let appState: AppState
    private let queue = DispatchQueue(label: "org.lockbox.cli-server", qos: .userInitiated)
    private let connections = DispatchQueue(
        label: "org.lockbox.cli-connections",
        qos: .userInitiated,
        attributes: .concurrent
    )
    private var listenFD: Int32 = -1
    private var source: DispatchSourceRead?
    private var boundPath: String?
    private var defaultsObserver: DefaultsChangeObserver?
    private var stageObserver: AnyCancellable?

    // Main-thread only. Decisions last until the vault locks.
    private var decisions: [String: Bool] = [:]
    private var waiters: [String: [(Bool) -> Void]] = [:]
    private var promptQueue: [String] = []
    private var isPrompting = false
    private var sessionGeneration = 0

    init(appState: AppState) {
        self.appState = appState
        apply()
        defaultsObserver = DefaultsChangeObserver { [weak self] in
            self?.apply()
        }
        stageObserver = appState.security.$stage.sink { [weak self] stage in
            guard stage != .unlocked else { return }
            self?.resetApprovals()
        }
    }

    deinit {
        stop()
    }

    private var enabled: Bool {
        UserDefaults.standard.bool(forKey: Self.enabledKey)
    }

    private var socketPath: String {
        AppPaths.cliSocket.path
    }

    private func apply() {
        if enabled, listenFD < 0, appState.session.vault != nil {
            start()
        } else if !enabled, listenFD >= 0 {
            stop()
        }
    }

    private func start() {
        let path = socketPath
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        let pathBytes = path.utf8CString
        guard pathBytes.count <= capacity else {
            close(fd)
            return
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            pathBytes.withUnsafeBytes { source in
                raw.copyMemory(from: source)
            }
        }
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                bind(fd, sockaddrPointer, size)
            }
        }
        guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 4) == 0 else {
            close(fd)
            unlink(path)
            return
        }

        listenFD = fd
        boundPath = path
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptConnection()
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        self.source = source
    }

    func stop() {
        source?.cancel()
        source = nil
        listenFD = -1
        if let boundPath {
            unlink(boundPath)
            self.boundPath = nil
        }
    }

    private func acceptConnection() {
        let client = accept(listenFD, nil, nil)
        guard client >= 0 else { return }
        connections.async { [weak self] in
            defer { close(client) }
            self?.serve(client)
        }
    }

    private func serve(_ client: Int32) {

        var one: Int32 = 1
        setsockopt(
            client,
            SOL_SOCKET,
            SO_NOSIGPIPE,
            &one,
            socklen_t(MemoryLayout<Int32>.size)
        )
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        let timeoutSize = socklen_t(MemoryLayout<timeval>.size)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, timeoutSize)
        setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &timeout, timeoutSize)

        guard peerIsSameUser(client) else { return }

        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var received = Data()
        while !received.contains(0x0A), received.count < buffer.count {
            let count = read(client, &buffer, buffer.count - received.count)
            guard count > 0 else { break }
            received.append(contentsOf: buffer[0..<count])
        }
        guard let newline = received.firstIndex(of: 0x0A) else { return }
        let response = handle(received.prefix(upTo: newline), peer: peerExecutablePath(client))
        response.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let written = write(client, bytes.baseAddress! + offset, bytes.count - offset)
                guard written > 0 else { return }
                offset += written
            }
        }
    }

    private func peerIsSameUser(_ fd: Int32) -> Bool {
        var credentials = xucred()
        var length = socklen_t(MemoryLayout<xucred>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERCRED, &credentials, &length) == 0,
              length == socklen_t(MemoryLayout<xucred>.size),
              credentials.cr_version == XUCRED_VERSION
        else {
            return false
        }
        return credentials.cr_uid == getuid()
    }

    private func peerExecutablePath(_ fd: Int32) -> String? {
        var pid: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0, pid > 0 else {
            return nil
        }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    private func handle(_ requestData: Data, peer: String?) -> Data {
        var response = DispatchQueue.main.sync {
            precheck(requestData)
        }
        if response == nil {
            response = awaitApproval(for: peer)
                ? DispatchQueue.main.sync { handleOnMain(requestData) }
                : ["ok": false, "error": "access denied in Lockbox"]
        }
        var data = (try? JSONSerialization.data(withJSONObject: response ?? [:])) ?? Data()
        data.append(0x0A)
        return data
    }

    // Answers bad and locked requests without asking for approval.
    private func precheck(_ requestData: Data) -> [String: Any]? {
        guard let request = try? JSONSerialization.jsonObject(with: requestData) as? [String: Any],
              request["cmd"] is String
        else {
            return ["ok": false, "error": "bad-request"]
        }
        guard appState.security.stage == .unlocked, appState.session.vault != nil else {
            return ["ok": false, "error": "locked"]
        }
        return nil
    }

    private func awaitApproval(for peer: String?) -> Bool {
        guard let peer else { return false }
        let semaphore = DispatchSemaphore(value: 0)
        var allowed = false
        DispatchQueue.main.async {
            self.requestApproval(for: peer) { decision in
                allowed = decision
                semaphore.signal()
            }
        }
        guard semaphore.wait(timeout: .now() + Self.approvalTimeout) == .success else {
            return false
        }
        return allowed
    }

    private func requestApproval(for path: String, completion: @escaping (Bool) -> Void) {
        guard appState.security.stage == .unlocked else { return completion(false) }
        if let decision = decisions[path] { return completion(decision) }
        if waiters[path] != nil {
            waiters[path]?.append(completion)
            return
        }
        waiters[path] = [completion]
        promptQueue.append(path)
        presentNextPrompt()
    }

    private func presentNextPrompt() {
        guard !isPrompting, !promptQueue.isEmpty else { return }
        let path = promptQueue.removeFirst()
        let generation = sessionGeneration
        isPrompting = true
        NSApp.activate(ignoringOtherApps: true)
        let name = (path as NSString).lastPathComponent
        let alert = NSAlert()
        alert.messageText = String(localized: "Allow “\(name)” to access Lockbox?")
        alert.informativeText = String(localized: "\(path) wants to read or change secrets in your vault. Your answer applies until Lockbox locks.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: String(localized: "Allow"))
        alert.addButton(withTitle: String(localized: "Deny"))
        let allowed = MacAlerts.present(alert) == .alertFirstButtonReturn
        isPrompting = false
        if generation == sessionGeneration, appState.security.stage == .unlocked {
            decisions[path] = allowed
            waiters.removeValue(forKey: path)?.forEach { $0(allowed) }
        }
        presentNextPrompt()
    }

    private func resetApprovals() {
        sessionGeneration += 1
        decisions.removeAll()
        promptQueue.removeAll()
        let pending = waiters.values.flatMap { $0 }
        waiters.removeAll()
        pending.forEach { $0(false) }
        // forceLock may already have aborted it via MacAlerts.
        if isPrompting, NSApp.modalWindow != nil {
            NSApp.abortModal()
        }
    }

    private func handleOnMain(_ requestData: Data) -> [String: Any] {
        guard let request = try? JSONSerialization.jsonObject(with: requestData) as? [String: Any],
              let command = request["cmd"] as? String
        else {
            return ["ok": false, "error": "bad-request"]
        }
        guard appState.security.stage == .unlocked, let vault = appState.session.vault else {
            return ["ok": false, "error": "locked"]
        }
        do {
            switch command {
            case "list":
                return try list(vault: vault)
            case "get", "fields", "totp":
                return try withResolved(request["query"], vault: vault) { secret in
                    respond(command: command, secret: secret, request: request)
                }
            case "create":
                return try create(request, vault: vault)
            case "set":
                return try setField(request, vault: vault)
            case "trash":
                return try withResolved(request["query"], vault: vault, exactOnly: true) { secret in
                    try vault.deleteSecret(id: secret.id)
                    try? appState.library.reload()
                    return ["ok": true, "value": secret.title]
                }
            default:
                return ["ok": false, "error": "bad-request"]
            }
        } catch {
            return ["ok": false, "error": VaultSession.message(for: error)]
        }
    }

    private func withResolved(
        _ query: Any?,
        vault: Vault,
        exactOnly: Bool = false,
        _ body: (Secret) throws -> [String: Any]
    ) throws -> [String: Any] {
        guard let query = query as? String else {
            return ["ok": false, "error": "bad-request"]
        }
        switch try resolve(query, vault: vault, exactOnly: exactOnly) {
        case .none:
            return ["ok": false, "error": "not-found"]
        case .ambiguous(let titles):
            return ["ok": false, "error": "ambiguous", "candidates": titles]
        case .match(let secret):
            return try body(secret)
        }
    }

    private func list(vault: Vault) throws -> [String: Any] {
        let secrets = try vault.listSecrets().map { summary in
            [
                "title": summary.title,
                "type": summary.secretType.cliName,
                "folder": summary.project,
            ]
        }
        return ["ok": true, "secrets": secrets]
    }

    private func create(_ request: [String: Any], vault: Vault) throws -> [String: Any] {
        guard let title = request["title"] as? String,
              !title.trimmingCharacters(in: .whitespaces).isEmpty
        else {
            return ["ok": false, "error": "bad-request"]
        }
        guard let type = SecretType(cliName: request["type"] as? String ?? "secure-item") else {
            return ["ok": false, "error": "unknown type. Use api-key, token, ssh-key, env-file or secure-item"]
        }
        guard let environment = Environment(cliName: request["environment"] as? String ?? "dev") else {
            return ["ok": false, "error": "unknown environment. Use dev, staging or prod"]
        }
        let rawFields = request["fields"] as? [[String: Any]] ?? []
        let fields = rawFields.compactMap { raw -> SecretField? in
            guard let name = raw["name"] as? String, let value = raw["value"] as? String else {
                return nil
            }
            return SecretField(name: name, value: value, hidden: raw["hidden"] as? Bool ?? true)
        }
        let draft = SecretDraft(
            id: nil,
            title: title,
            project: (request["folder"] as? String) ?? VaultLimits.defaultFolder,
            environment: environment,
            secretType: type,
            fields: fields.isEmpty ? type.starterFields : fields,
            notes: "",
            url: "",
            expiresAt: nil
        )
        let saved = try vault.saveSecret(draft: draft)
        try? appState.library.reload()
        return ["ok": true, "value": saved.title]
    }

    private func setField(_ request: [String: Any], vault: Vault) throws -> [String: Any] {
        guard let name = request["field"] as? String,
              !name.isEmpty,
              let value = request["value"] as? String
        else {
            return ["ok": false, "error": "bad-request"]
        }
        return try withResolved(request["query"], vault: vault) { secret in
            var fields = secret.fields
            if let index = fields.firstIndex(where: {
                $0.name.lowercased() == name.lowercased()
            }) {
                fields[index] = SecretField(
                    name: fields[index].name,
                    value: value,
                    hidden: fields[index].hidden
                )
            } else {
                fields.append(SecretField(name: name, value: value, hidden: true))
            }
            _ = try vault.saveSecret(draft: secret.makeDraft(id: secret.id, fields: fields))
            try? appState.library.reload()
            return ["ok": true, "value": secret.title]
        }
    }

    private enum Resolution {
        case none
        case ambiguous([String])
        case match(Secret)
    }

    private func resolve(_ query: String, vault: Vault, exactOnly: Bool) throws -> Resolution {
        let summaries = try vault.listSecrets()
        let lowered = query.lowercased()
        var candidates = summaries.filter { $0.title.lowercased() == lowered }
        if candidates.isEmpty, !exactOnly {
            candidates = summaries.filter { $0.title.lowercased().contains(lowered) }
        }
        switch candidates.count {
        case 0:
            return .none
        case 1:
            return .match(try vault.getSecret(id: candidates[0].id))
        default:
            return .ambiguous(candidates.map(\.title))
        }
    }

    private func respond(
        command: String,
        secret: Secret,
        request: [String: Any]
    ) -> [String: Any] {
        let fields = secret.editorFields
        switch command {
        case "fields":
            return [
                "ok": true,
                "fields": fields.map { ["name": $0.name, "value": $0.value] },
            ]
        case "totp":
            guard let config = fields.lazy.compactMap({ TOTP.config(for: $0) }).first else {
                return ["ok": false, "error": "that secret has no one-time code"]
            }
            return ["ok": true, "value": TOTP.code(config)]
        default:
            if let fieldName = request["field"] as? String {
                guard let field = fields.first(where: {
                    $0.name.lowercased() == fieldName.lowercased()
                }) else {
                    return ["ok": false, "error": "no field named \(fieldName)"]
                }
                return ["ok": true, "value": field.value]
            }
            guard let field = secret.primaryField else {
                return ["ok": false, "error": "that secret is empty"]
            }
            return ["ok": true, "value": field.value]
        }
    }
}
