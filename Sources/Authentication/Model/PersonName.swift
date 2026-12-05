import Foundation

public struct PersonName: Hashable, Sendable {
    public let givenName: String?
    public let familyName: String?

    public init(givenName: String? = nil, familyName: String? = nil) {
        self.givenName = givenName
        self.familyName = familyName
    }

    public init?(components: PersonNameComponents?) {
        guard let components else { return nil }
        guard components.givenName != nil || components.familyName != nil else { return nil }
        self.givenName = components.givenName
        self.familyName = components.familyName
    }
}
