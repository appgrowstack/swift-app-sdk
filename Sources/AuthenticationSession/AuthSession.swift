import Foundation
import Authentication

public struct AuthSession: Sendable, Equatable, Codable {
    public struct User: Sendable, Equatable, Codable {
        public let id: String
        public let linkedProviders: [AuthProviderID]
        public let createdAt: Date

        public init(id: String, linkedProviders: [AuthProviderID], createdAt: Date) {
            self.id = id
            self.linkedProviders = linkedProviders
            self.createdAt = createdAt
        }

        public var authUser: AuthUser {
            let providerIDs = linkedProviders.filter { $0 != .anonymous }
            return AuthUser(id: id, isAnonymous: providerIDs.isEmpty, providerIDs: providerIDs)
        }

        private enum CodingKeys: String, CodingKey {
            case id, linkedProviders, createdAt
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            linkedProviders = try container.decode([String].self, forKey: .linkedProviders)
                .map(AuthProviderID.init(rawValue:))
            createdAt = try container.decode(EpochMilliseconds.self, forKey: .createdAt).date
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(id, forKey: .id)
            try container.encode(linkedProviders.map(\.rawValue), forKey: .linkedProviders)
            try container.encode(EpochMilliseconds(createdAt), forKey: .createdAt)
        }
    }

    public struct Person: Sendable, Equatable, Codable {
        public let personID: String
        public let merged: Bool
        public let mergedFrom: String?
        public let userToken: UserToken?

        public init(personID: String, merged: Bool, mergedFrom: String? = nil, userToken: UserToken? = nil) {
            self.personID = personID
            self.merged = merged
            self.mergedFrom = mergedFrom
            self.userToken = userToken
        }

        private enum CodingKeys: String, CodingKey {
            case personID = "person_id"
            case merged
            case mergedFrom = "merged_from"
            case userToken = "user_token"
            case userTokenUntil = "user_token_until"
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            personID = try container.decode(String.self, forKey: .personID)
            merged = try container.decode(Bool.self, forKey: .merged)
            mergedFrom = try container.decodeIfPresent(String.self, forKey: .mergedFrom)
            if let value = try container.decodeIfPresent(String.self, forKey: .userToken),
               let until = try container.decodeIfPresent(EpochMilliseconds.self, forKey: .userTokenUntil) {
                userToken = UserToken(value: value, expiresAt: until.date)
            } else {
                userToken = nil
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(personID, forKey: .personID)
            try container.encode(merged, forKey: .merged)
            try container.encodeIfPresent(mergedFrom, forKey: .mergedFrom)
            try container.encodeIfPresent(userToken?.value, forKey: .userToken)
            try container.encodeIfPresent(userToken.map { EpochMilliseconds($0.expiresAt) }, forKey: .userTokenUntil)
        }
    }

    public struct UserToken: Sendable, Equatable {
        public let value: String
        public let expiresAt: Date

        public init(value: String, expiresAt: Date) {
            self.value = value
            self.expiresAt = expiresAt
        }
    }

    public let user: User
    public let accessToken: String
    public let accessTokenExpiresAt: Date
    public let refreshToken: String
    public let person: Person?

    public init(user: User, accessToken: String, accessTokenExpiresAt: Date, refreshToken: String, person: Person? = nil) {
        self.user = user
        self.accessToken = accessToken
        self.accessTokenExpiresAt = accessTokenExpiresAt
        self.refreshToken = refreshToken
        self.person = person
    }

    private enum CodingKeys: String, CodingKey {
        case user, accessToken, accessTokenExpiresAt, refreshToken
        case person = "appgrowstack"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        user = try container.decode(User.self, forKey: .user)
        accessToken = try container.decode(String.self, forKey: .accessToken)
        accessTokenExpiresAt = try container.decode(EpochMilliseconds.self, forKey: .accessTokenExpiresAt).date
        refreshToken = try container.decode(String.self, forKey: .refreshToken)
        person = try? container.decodeIfPresent(Person.self, forKey: .person)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(user, forKey: .user)
        try container.encode(accessToken, forKey: .accessToken)
        try container.encode(EpochMilliseconds(accessTokenExpiresAt), forKey: .accessTokenExpiresAt)
        try container.encode(refreshToken, forKey: .refreshToken)
        try container.encodeIfPresent(person, forKey: .person)
    }
}

extension AuthSession {
    func keepingPerson(of previous: AuthSession) -> AuthSession {
        guard person == nil, user.id == previous.user.id else { return self }
        return AuthSession(user: user, accessToken: accessToken, accessTokenExpiresAt: accessTokenExpiresAt,
                           refreshToken: refreshToken, person: previous.person)
    }
}

extension AuthSession.UserToken: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "UserToken(value: <redacted>, expiresAt: \(expiresAt))" }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(self, children: ["value": "<redacted>", "expiresAt": expiresAt], displayStyle: .struct)
    }
}

extension AuthSession: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String {
        "AuthSession(user: \(user.id), linkedProviders: \(user.linkedProviders.map(\.rawValue)), "
            + "accessToken: <redacted>, accessTokenExpiresAt: \(accessTokenExpiresAt), refreshToken: <redacted>)"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(
            self,
            children: ["user": user, "accessTokenExpiresAt": accessTokenExpiresAt, "tokens": "<redacted>"],
            displayStyle: .struct
        )
    }
}

private struct EpochMilliseconds: Codable {
    let date: Date

    init(_ date: Date) {
        self.date = date
    }

    init(from decoder: any Decoder) throws {
        let milliseconds = try decoder.singleValueContainer().decode(Double.self)
        date = Date(timeIntervalSince1970: milliseconds / 1000)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Int64((date.timeIntervalSince1970 * 1000).rounded()))
    }
}
