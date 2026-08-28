import Foundation

final class CLIServer {
    static let enabledKey = "cliAccessEnabled"

    private let appState: AppState
    private let queue = DispatchQueue(label: "org.lockbox.cli-server", qos: .userInitiated)
    private var listenFD: Int32 = -1
    private var source: DispatchSourceRead?
    private var boundPath: String?

    init(appState: AppState) {
        self.appState = appState
        update()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(defaultsChanged),
            name: UserDefaults.didChangeNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        stop()
    }

    private var enabled: Bool {
        UserDefaults.standard.bool(forKey: Self.enabledKey)
    }

    private var socketPath: String {
        (appState.vaultPath as NSString)
            .deletingLastPathComponent
            .appending("/cli.sock")
    }

    @objc private func defaultsChanged() {
        DispatchQueue.main.async { [weak self] in
            self?.update()
        }
    }

    private func update() {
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
        defer { close(client) }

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
        let response = handle(received.prefix(upTo: newline))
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

    private func handle(_ requestData: Data) -> Data {
        let response = DispatchQueue.main.sync {
            handleOnMain(requestData)
        }
        var data = (try? JSONSerialization.data(withJSONObject: response)) ?? Data()
        data.append(0x0A)
        return data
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
                let secrets = try vault.listSecrets().map { summary in
                    [
                        "title": summary.title,
                        "type": summary.secretType.singular,
                        "folder": summary.project,
                    ]
                }
                return ["ok": true, "secrets": secrets]
            case "get", "fields", "totp":
                guard let query = request["query"] as? String else {
                    return ["ok": false, "error": "bad-request"]
                }
                let secret = try resolve(query, vault: vault)
                switch secret {
                case .none:
                    return ["ok": false, "error": "not-found"]
                case .ambiguous(let titles):
                    return ["ok": false, "error": "ambiguous", "candidates": titles]
                case .match(let secret):
                    return respond(command: command, secret: secret, request: request)
                }
            default:
                return ["ok": false, "error": "bad-request"]
            }
        } catch {
            return ["ok": false, "error": VaultSession.message(for: error)]
        }
    }

    private enum Resolution {
        case none
        case ambiguous([String])
        case match(Secret)
    }

    private func resolve(_ query: String, vault: Vault) throws -> Resolution {
        let summaries = try vault.listSecrets()
        let lowered = query.lowercased()
        var candidates = summaries.filter { $0.title.lowercased() == lowered }
        if candidates.isEmpty {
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
        let fields = secret.fields.map(EditorField.init)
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
            guard let field = fields.first(where: { !$0.value.isEmpty }) else {
                return ["ok": false, "error": "that secret is empty"]
            }
            return ["ok": true, "value": field.value]
        }
    }
}
