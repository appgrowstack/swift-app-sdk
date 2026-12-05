import CryptoKit
import Foundation

public struct CampaignSigningKey: Sendable, Hashable {
    public let id: String
    public let publicKey: Data

    public init(id: String, publicKey: Data) {
        self.id = id
        self.publicKey = publicKey
    }

    public init?(id: String, base64: String) {
        guard let data = Data(base64Encoded: base64), data.count == 32 else { return nil }
        self.init(id: id, publicKey: data)
    }
}

public enum CampaignSignature {
    public static let maxKeys = 2

    public static func verify(_ data: Data, keys: [CampaignSigningKey]) -> Bool {
        let keys = Array(keys.prefix(maxKeys))
        guard !keys.isEmpty else { return true }
        guard case .object(var object)? = JSONValue.parse(data),
              let signatureText = object["signature"]?.string, let keyID = object["key_id"]?.string,
              let signature = Data(base64Encoded: signatureText),
              let key = keys.first(where: { $0.id == keyID }),
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: key.publicKey) else { return false }
        object["signature"] = nil
        object["key_id"] = nil
        return publicKey.isValidSignature(signature, for: canonical(.object(object)))
    }

    public static func canonical(_ data: Data) -> Data? {
        JSONValue.parse(data).map(canonical)
    }

    static func canonical(_ value: JSONValue) -> Data {
        var out = ""
        write(value, into: &out)
        return Data(out.utf8)
    }

    private static func write(_ value: JSONValue, into out: inout String) {
        switch value {
        case .null: out += "null"
        case .bool(let flag): out += flag ? "true" : "false"
        case .int(let number): out += String(number)
        case .double(let number): out += javaScriptNumber(number)
        case .string(let text): writeString(text, into: &out)
        case .array(let items):
            out += "["
            for (index, item) in items.enumerated() {
                if index > 0 { out += "," }
                write(item, into: &out)
            }
            out += "]"
        case .object(let object):
            out += "{"
            let keys = object.keys.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
            for (index, key) in keys.enumerated() {
                if index > 0 { out += "," }
                writeString(key, into: &out)
                out += ":"
                write(object[key]!, into: &out)
            }
            out += "}"
        }
    }

    private static func writeString(_ text: String, into out: inout String) {
        out += "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
    }

    public static func javaScriptNumber(_ number: Double) -> String {
        guard number.isFinite else { return "null" }
        if number == 0 { return "0" }
        let sign = number < 0 ? "-" : ""
        let text = "\(abs(number))"
        let parts = text.split(separator: "e", maxSplits: 1)
        let exponent = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        let mantissa = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        let whole = String(mantissa[0])
        let fraction = mantissa.count > 1 ? String(mantissa[1]) : ""
        var digits = Array(whole + fraction)
        var point = whole.count + exponent
        while digits.first == "0" { digits.removeFirst(); point -= 1 }
        while digits.last == "0" { digits.removeLast() }
        let k = digits.count
        let d = String(digits)
        if k <= point, point <= 21 { return sign + d + String(repeating: "0", count: point - k) }
        if 0 < point, point <= 21 { return sign + String(digits[..<point]) + "." + String(digits[point...]) }
        if -6 < point, point <= 0 { return sign + "0." + String(repeating: "0", count: -point) + d }
        let e = point - 1
        let written = e < 0 ? "-\(-e)" : "+\(e)"
        return sign + (k == 1 ? d : String(digits[0]) + "." + String(digits[1...])) + "e" + written
    }
}
