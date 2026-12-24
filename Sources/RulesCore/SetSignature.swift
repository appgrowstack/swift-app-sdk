import CryptoKit
import Foundation

public struct SigningKey: Sendable, Hashable {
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

public enum SetSignature {
    public static let maxKeys = 2

    public static func verify(_ data: Data, keys: [SigningKey]) -> Bool {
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

    public static func canonical(_ value: JSONValue) -> Data { value.data() }
}
