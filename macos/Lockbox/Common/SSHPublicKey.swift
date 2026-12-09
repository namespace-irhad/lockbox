import CryptoKit
import Foundation

struct SSHPublicKey: Equatable {
    private static let header = "-----BEGIN OPENSSH PRIVATE KEY-----"
    private static let footer = "-----END OPENSSH PRIVATE KEY-----"
    private static let magic = Data("openssh-key-v1\0".utf8)

    let authorizedKey: String
    let fingerprint: String

    init?(openSSHPrivateKey text: String) {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let start = lines.firstIndex(of: Self.header),
              let end = lines.firstIndex(of: Self.footer), start < end,
              let container = Data(base64Encoded: lines[(start + 1)..<end].joined()),
              container.starts(with: Self.magic)
        else { return nil }
        var reader = LengthPrefixedReader(rest: container.dropFirst(Self.magic.count))
        guard reader.readString() != nil, reader.readString() != nil, reader.readString() != nil,
              reader.readUInt32() == 1,
              let blob = reader.readString()
        else { return nil }
        var blobReader = LengthPrefixedReader(rest: blob)
        guard let type = blobReader.readString().flatMap({ String(data: $0, encoding: .ascii) }),
              type.hasPrefix("ssh-") || type.hasPrefix("ecdsa-")
        else { return nil }
        authorizedKey = "\(type) \(blob.base64EncodedString())"
        let digest = Data(SHA256.hash(data: blob)).base64EncodedString()
        fingerprint = "SHA256:" + digest.trimmingCharacters(in: CharacterSet(charactersIn: "="))
    }
}

private struct LengthPrefixedReader {
    var rest: Data

    mutating func readUInt32() -> UInt32? {
        guard rest.count >= 4 else { return nil }
        let value = rest.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        rest = rest.dropFirst(4)
        return value
    }

    mutating func readString() -> Data? {
        guard let length = readUInt32().map(Int.init), rest.count >= length else { return nil }
        let value = Data(rest.prefix(length))
        rest = rest.dropFirst(length)
        return value
    }
}
