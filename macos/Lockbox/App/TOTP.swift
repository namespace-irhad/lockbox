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
    static func config(for field: EditorField) -> TOTPConfig? {
        let value = field.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if value.lowercased().hasPrefix("otpauth://") {
            return parseURI(value)
        }
        let name = field.name.trimmingCharacters(in: .whitespaces).lowercased()
        guard name == "totp" || name == "otp" || name == "2fa" else { return nil }
        let cleaned = value.filter { $0 != " " && $0 != "-" && $0 != "=" }
        guard cleaned.count >= 16, let secret = base32Decode(value) else { return nil }
        return TOTPConfig(secret: secret)
    }

    static func code(_ config: TOTPConfig, at date: Date = Date()) -> String {
        let counter = UInt64(date.timeIntervalSince1970) / UInt64(config.period)
        var message = counter.bigEndian
        let data = Data(bytes: &message, count: 8)
        let mac: Data
        switch config.algorithm {
        case .sha1:
            mac = Data(HMAC<Insecure.SHA1>.authenticationCode(for: data, using: SymmetricKey(data: config.secret)))
        case .sha256:
            mac = Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: config.secret)))
        case .sha512:
            mac = Data(HMAC<SHA512>.authenticationCode(for: data, using: SymmetricKey(data: config.secret)))
        }
        let offset = Int(mac[mac.count - 1] & 0x0f)
        let truncated = (UInt32(mac[offset] & 0x7f) << 24)
            | (UInt32(mac[offset + 1]) << 16)
            | (UInt32(mac[offset + 2]) << 8)
            | UInt32(mac[offset + 3])
        let modulo = UInt32(pow(10, Double(config.digits)))
        return String(format: "%0\(config.digits)d", truncated % modulo)
    }

    static func secondsRemaining(_ config: TOTPConfig, at date: Date = Date()) -> Int {
        let period = config.period
        return period - Int(date.timeIntervalSince1970) % period
    }

    private static func parseURI(_ raw: String) -> TOTPConfig? {
        guard let components = URLComponents(string: raw),
              components.scheme == "otpauth",
              components.host == "totp",
              let items = components.queryItems,
              let secretParam = items.first(where: { $0.name.lowercased() == "secret" })?.value,
              let secret = base32Decode(secretParam)
        else { return nil }
        var config = TOTPConfig(secret: secret)
        if let digits = items.first(where: { $0.name.lowercased() == "digits" })?.value.flatMap(Int.init),
           (6...8).contains(digits)
        {
            config.digits = digits
        }
        if let period = items.first(where: { $0.name.lowercased() == "period" })?.value.flatMap(Int.init),
           period > 0
        {
            config.period = period
        }
        if let algorithm = items.first(where: { $0.name.lowercased() == "algorithm" })?.value
            .flatMap({ TOTPConfig.Algorithm(rawValue: $0.uppercased()) })
        {
            config.algorithm = algorithm
        }
        return config
    }

    static func base32Decode(_ input: String) -> Data? {
        let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
        var values: [UInt8] = []
        for char in input.uppercased() where char != " " && char != "-" && char != "=" {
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
