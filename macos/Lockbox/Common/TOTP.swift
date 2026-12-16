import CryptoKit
import Foundation

struct TOTPConfig: Equatable {
    var secret: Data
    var digits: Int = 6
    var period: Int = 30
    var algorithm: Algorithm = .sha1

    enum Algorithm: String {
        case sha1 = "SHA1"
        case sha256 = "SHA256"
        case sha512 = "SHA512"
    }
}

enum TOTP {
    static let fieldNames: Set<String> = ["totp", "otp", "2fa"]

    private static let uriPrefix = "otpauth://"
    private static let minimumSecretCharacters = 16
    private static let copiesNextCodeBelowSeconds = 5
    private static let allowedDigits = 6...8
    private static let separators: Set<Character> = [" ", "-", "="]

    static func config(fieldName: String, value: String) -> TOTPConfig? {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if value.lowercased().hasPrefix(uriPrefix) {
            return parseURI(value)
        }
        let name = fieldName.trimmingCharacters(in: .whitespaces).lowercased()
        guard fieldNames.contains(name) else { return nil }
        let secretCharacters = value.filter { !separators.contains($0) }
        guard secretCharacters.count >= minimumSecretCharacters,
              let secret = base32Decode(value)
        else { return nil }
        return TOTPConfig(secret: secret)
    }

    static func code(_ config: TOTPConfig, at date: Date = Date()) -> String {
        let counter = UInt64(date.timeIntervalSince1970) / UInt64(config.period)
        var message = counter.bigEndian
        let data = Data(bytes: &message, count: 8)
        let key = SymmetricKey(data: config.secret)
        let mac: Data
        switch config.algorithm {
        case .sha1: mac = hmac(Insecure.SHA1.self, of: data, key: key)
        case .sha256: mac = hmac(SHA256.self, of: data, key: key)
        case .sha512: mac = hmac(SHA512.self, of: data, key: key)
        }
        let offset = Int(mac[mac.count - 1] & 0x0f)
        let truncated = (UInt32(mac[offset] & 0x7f) << 24)
            | (UInt32(mac[offset + 1]) << 16)
            | (UInt32(mac[offset + 2]) << 8)
            | UInt32(mac[offset + 3])
        let modulo = UInt32(pow(10, Double(config.digits)))
        return String(format: "%0\(config.digits)d", truncated % modulo)
    }

    static func codeToCopy(_ config: TOTPConfig, at date: Date = Date()) -> (code: String, isNext: Bool) {
        let isNext = secondsRemaining(config, at: date) < copiesNextCodeBelowSeconds
        let codeDate = isNext ? date.addingTimeInterval(Double(config.period)) : date
        return (code(config, at: codeDate), isNext)
    }

    static func secondsRemaining(_ config: TOTPConfig, at date: Date = Date()) -> Int {
        let period = config.period
        return period - Int(date.timeIntervalSince1970) % period
    }

    private static func hmac<Hash: HashFunction>(_: Hash.Type, of message: Data, key: SymmetricKey) -> Data {
        Data(HMAC<Hash>.authenticationCode(for: message, using: key))
    }

    private static func parseURI(_ raw: String) -> TOTPConfig? {
        guard let components = URLComponents(string: raw),
              components.scheme == "otpauth",
              components.host == "totp",
              let items = components.queryItems
        else { return nil }
        let parameters = Dictionary(
            items.map { ($0.name.lowercased(), $0.value ?? "") },
            uniquingKeysWith: { first, _ in first }
        )
        guard let secret = parameters["secret"].flatMap(base32Decode) else { return nil }
        var config = TOTPConfig(secret: secret)
        if let digits = parameters["digits"].flatMap(Int.init), allowedDigits.contains(digits) {
            config.digits = digits
        }
        if let period = parameters["period"].flatMap(Int.init), period > 0 {
            config.period = period
        }
        if let algorithm = parameters["algorithm"]
            .flatMap({ TOTPConfig.Algorithm(rawValue: $0.uppercased()) })
        {
            config.algorithm = algorithm
        }
        return config
    }

    static func base32Decode(_ input: String) -> Data? {
        let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
        var values: [UInt8] = []
        for char in input.uppercased() where !separators.contains(char) {
            guard let index = alphabet.firstIndex(of: char) else { return nil }
            values.append(UInt8(alphabet.distance(from: alphabet.startIndex, to: index)))
        }
        guard !values.isEmpty else { return nil }
        var output = Data()
        var buffer: UInt32 = 0
        var bits = 0
        for value in values {
            buffer = (buffer << 5) | UInt32(value)
            bits += 5
            if bits >= 8 {
                bits -= 8
                output.append(UInt8((buffer >> UInt32(bits)) & 0xff))
            }
        }
        return output.isEmpty ? nil : output
    }
}
