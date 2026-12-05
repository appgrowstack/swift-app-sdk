import Foundation

public struct AuthProviderID: RawRepresentable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let apple = AuthProviderID(rawValue: "apple")

    public static let google = AuthProviderID(rawValue: "google")

    public static let anonymous = AuthProviderID(rawValue: "anonymous")
}

extension AuthProviderID: CustomStringConvertible {
    public var description: String { rawValue }
}
