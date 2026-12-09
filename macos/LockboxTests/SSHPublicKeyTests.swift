import Foundation
import Testing

@Suite struct SSHPublicKeyTests {
    private static let publicBlob = "AAAAC3NzaC1lZDI1NTE5AAAAIK/nt0nWDlQ/oENUoALTrhnZ5M5m0+Lh1+AY5KlC99QJ"

    private func lengthPrefixed(_ data: Data) -> Data {
        withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) } + data
    }

    private func privateKeyFile(publicBlob: Data, keyCount: UInt32 = 1) -> String {
        var container = Data("openssh-key-v1\0".utf8)
        container += lengthPrefixed(Data("none".utf8))
        container += lengthPrefixed(Data("none".utf8))
        container += lengthPrefixed(Data())
        container += withUnsafeBytes(of: keyCount.bigEndian) { Data($0) }
        container += lengthPrefixed(publicBlob)
        container += lengthPrefixed(Data(repeating: 7, count: 64))
        let body = container.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        return "-----BEGIN OPENSSH PRIVATE KEY-----\n\(body)\n-----END OPENSSH PRIVATE KEY-----\n"
    }

    @Test func readsThePublicKeyAndFingerprintLikeSSHKeygen() throws {
        let blob = try #require(Data(base64Encoded: Self.publicBlob))
        let key = try #require(SSHPublicKey(openSSHPrivateKey: privateKeyFile(publicBlob: blob)))
        #expect(key.authorizedKey == "ssh-ed25519 \(Self.publicBlob)")
        #expect(key.fingerprint == "SHA256:o738Ya6OF+NEjnHI49dBc1C9uCW7GHe27fHfnHHl0vs")
    }

    @Test func ignoresAnythingThatIsNotOneOpenSSHKey() throws {
        let blob = try #require(Data(base64Encoded: Self.publicBlob))
        #expect(SSHPublicKey(openSSHPrivateKey: "") == nil)
        #expect(SSHPublicKey(openSSHPrivateKey: "-----BEGIN RSA PRIVATE KEY-----\nMIIE\n-----END RSA PRIVATE KEY-----") == nil)
        #expect(SSHPublicKey(openSSHPrivateKey: privateKeyFile(publicBlob: blob, keyCount: 2)) == nil)
        #expect(SSHPublicKey(openSSHPrivateKey: privateKeyFile(publicBlob: Data("junk".utf8))) == nil)
        let truncated = String(privateKeyFile(publicBlob: blob).prefix(90))
        #expect(SSHPublicKey(openSSHPrivateKey: truncated) == nil)
    }
}
