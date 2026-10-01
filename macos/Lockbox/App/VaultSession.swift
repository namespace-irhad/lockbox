import Foundation

final class VaultSession {
    private(set) var vault: Vault?
    private let queue = DispatchQueue(label: "ba.lockbox.vault", qos: .userInitiated)
    private var depth = 0

    var onBusyChanged: ((Bool) -> Void)?
    var onError: ((String?) -> Void)?
    var onSettled: (() -> Void)?

    func open(path: String) throws {
        vault = try Vault.open(path: path)
    }

    func close() {
        vault = nil
    }

    func require() throws -> Vault {
        guard let vault else {
            throw VaultError.Internal(reason: String(localized: "Vault is not open."))
        }
        return vault
    }

    func perform(_ work: () throws -> Void) {
        begin()
        defer { end() }
        do {
            try work()
        } catch {
            onError?(Self.message(for: error))
        }
    }

    func performAsync<T>(
        _ work: @escaping (Vault) throws -> T,
        onSuccess: @escaping (T) -> Void,
        onFailure: ((Error) -> Void)? = nil
    ) {
        guard let vault else {
            onError?(String(localized: "Vault is not open."))
            return
        }
        begin()
        queue.async { [weak self] in
            let outcome = Result { try work(vault) }
            DispatchQueue.main.async {
                guard let self else { return }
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

    // Nested perform calls share one busy span; busy/settled fire only at the outermost level.
    private func begin() {
        depth += 1
        if depth == 1 {
            onBusyChanged?(true)
        }
        onError?(nil)
    }

    private func end() {
        depth -= 1
        guard depth == 0 else { return }
        onBusyChanged?(false)
        onSettled?()
    }

    static func message(for error: Error) -> String {
        (error as? VaultError)?.userMessage ?? error.localizedDescription
    }
}
