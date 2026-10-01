import CryptoKit
import Foundation
import LocalAuthentication

enum BiometricError: Error {
    case unavailable
    case failed
}

enum BiometricUnlock {
    private static var blobURL: URL {
        AppPaths.biometricBlob
    }

    static var isAvailable: Bool {
        SecureEnclave.isAvailable
            && LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    static var isEnrolled: Bool {
        FileManager.default.fileExists(atPath: blobURL.path)
    }

    static func enroll() throws -> Data {
        guard isAvailable,
              let access = SecAccessControlCreateWithFlags(
                  nil,
                  kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                  [.privateKeyUsage, .biometryCurrentSet],
                  nil
              )
        else { throw BiometricError.unavailable }

        let enclaveKey = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access)
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let shared = try ephemeral.sharedSecretFromKeyAgreement(with: enclaveKey.publicKey)
        let blob = Blob(
            enclaveKey: enclaveKey.dataRepresentation,
            ephemeralPublicKey: ephemeral.publicKey.rawRepresentation
        )
        let data = try JSONEncoder().encode(blob)
        try data.write(to: blobURL, options: .atomic)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: blobURL.path
        )
        return deviceKey(from: shared)
    }

    static func deviceKey() throws -> Data {
        let blob = try JSONDecoder().decode(Blob.self, from: Data(contentsOf: blobURL))
        let context = LAContext()
        var success = false
        var authError: Error?
        let semaphore = DispatchSemaphore(value: 0)
        context.evaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics,
            localizedReason: String(localized: "unlock your Lockbox vault")
        ) { ok, error in
            success = ok
            authError = error
            semaphore.signal()
        }
        semaphore.wait()
        guard success else { throw authError ?? BiometricError.failed }

        let enclaveKey = try SecureEnclave.P256.KeyAgreement.PrivateKey(
            dataRepresentation: blob.enclaveKey,
            authenticationContext: context
        )
        let ephemeralPublic = try P256.KeyAgreement.PublicKey(
            rawRepresentation: blob.ephemeralPublicKey
        )
        let shared = try enclaveKey.sharedSecretFromKeyAgreement(with: ephemeralPublic)
        return deviceKey(from: shared)
    }

    static func remove() {
        try? FileManager.default.removeItem(at: blobURL)
    }

    static func isCancellation(_ error: Error) -> Bool {
        guard let laError = error as? LAError else { return false }
        return [.userCancel, .systemCancel, .appCancel, .authenticationFailed]
            .contains(laError.code)
    }

    // Wrong device key, missing wrap, or a Secure Enclave key that no longer works
    // (biometry changed, blob damaged). Storage or other vault errors keep enrollment.
    static func isKeyInvalidated(_ error: Error) -> Bool {
        switch error {
        case VaultError.InvalidPassword, VaultError.DeviceKeyNotConfigured:
            return true
        case is VaultError, is LAError:
            return false
        case is CryptoKitError, is DecodingError:
            return true
        default:
            return (error as NSError).domain == NSOSStatusErrorDomain
        }
    }

    private static func deviceKey(from shared: SharedSecret) -> Data {
        let key = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: Data("lockbox".utf8),
            sharedInfo: Data("device-key-v1".utf8),
            outputByteCount: 32
        )
        return key.withUnsafeBytes { Data($0) }
    }

    private struct Blob: Codable {
        let enclaveKey: Data
        let ephemeralPublicKey: Data
    }
}
