import CryptoKit
import Foundation
import LocalAuthentication

enum BiometricError: Error {
    case unavailable
    case failed
}

enum BiometricUnlock {
    static var isAvailable: Bool {
        SecureEnclave.isAvailable
            && LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    static var isEnrolled: Bool {
        FileManager.default.fileExists(atPath: AppPaths.biometricBlob.path)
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
        try data.write(to: AppPaths.biometricBlob, options: .atomic)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: AppPaths.biometricBlob.path
        )
        return deviceKey(from: shared)
    }

    static func deviceKey(context: LAContext, reason: String) throws -> Data {
        let blob = try JSONDecoder().decode(Blob.self, from: Data(contentsOf: AppPaths.biometricBlob))
        var success = false
        var authError: Error?
        let semaphore = DispatchSemaphore(value: 0)
        context.evaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics,
            localizedReason: reason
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
        try? FileManager.default.removeItem(at: AppPaths.biometricBlob)
    }

    static func isCancellation(_ error: Error) -> Bool {
        guard let laError = error as? LAError else { return false }
        return [.userCancel, .systemCancel, .appCancel, .authenticationFailed]
            .contains(laError.code)
    }

    static func requiresReenrollment(after error: Error) -> Bool {
        switch error {
        case VaultError.InvalidDeviceKey, VaultError.DeviceKeyNotConfigured:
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
