import Foundation

@MainActor
final class VaultSession {
    private(set) var vault: Vault?
    private let queue = DispatchQueue(label: "app.lockbox.vault", qos: .userInitiated)
    private var nestedPerformDepth = 0

    var onBusyChanged: ((Bool) -> Void)?
    var onError: ((String?) -> Void)?
    var onSettled: (() -> Void)?
    var onOpened: (() -> Void)?

    func open(path: String) throws {
        vault = try Vault.open(path: path)
        onOpened?()
    }

    func restore(path: String, from backup: String, settingAsideAt setAside: String) throws {
        vault = nil
        vault = try Vault.restore(path: path, backup: backup, setAside: setAside)
        onOpened?()
    }

    func close() {
        vault = nil
    }

    func require() throws -> Vault {
        guard let vault else {
            throw VaultError.Internal(reason: "vault is not open")
        }
        return vault
    }

    @discardableResult
    func perform(_ work: () throws -> Void) -> Bool {
        begin()
        defer { end() }
        do {
            try work()
            return true
        } catch {
            onError?(Self.message(for: error))
            return false
        }
    }

    func performAsync<T: Sendable>(
        _ work: @escaping @Sendable (Vault) throws -> T,
        onSuccess: @escaping @MainActor (T) -> Void,
        onFailure: (@MainActor (Error) -> Void)? = nil
    ) {
        let vault: Vault
        do {
            vault = try require()
        } catch {
            onError?(Self.message(for: error))
            return
        }
        begin()
        queue.async {
            let outcome = Result { try work(vault) }
            DispatchQueue.main.async {
                switch outcome {
                case .success(let value):
                    onSuccess(value)
                case .failure(let error):
                    if let onFailure {
                        onFailure(error)
                    } else {
                        self.onError?(Self.message(for: error))
                    }
                }
                self.end()
            }
        }
    }

    private func begin() {
        nestedPerformDepth += 1
        if nestedPerformDepth == 1 {
            onBusyChanged?(true)
        }
        onError?(nil)
    }

    private func end() {
        nestedPerformDepth -= 1
        guard nestedPerformDepth == 0 else { return }
        onBusyChanged?(false)
        onSettled?()
    }

    nonisolated static func message(for error: Error) -> String {
        (error as? VaultError)?.userMessage ?? error.localizedDescription
    }
}
