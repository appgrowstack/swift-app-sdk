import Foundation

public struct DeviceRegistration: Sendable, Equatable, Codable {

    public var token: String?

    public var apnsEnvironment: APNsEnvironment

    public var timeZone: String

    public var locale: String

    public var appVersion: String

    public var authorization: NotificationAuthorization

    public init(
        token: String?,
        apnsEnvironment: APNsEnvironment,
        timeZone: String,
        locale: String,
        appVersion: String,
        authorization: NotificationAuthorization
    ) {
        self.token = token
        self.apnsEnvironment = apnsEnvironment
        self.timeZone = timeZone
        self.locale = locale
        self.appVersion = appVersion
        self.authorization = authorization
    }

    private enum CodingKeys: String, CodingKey {
        case token
        case apnsEnvironment = "apnsEnv"
        case timeZone = "tz"
        case locale
        case appVersion
        case authorization
    }
}

public struct DeviceContext: Sendable, Equatable {

    public var timeZone: String
    public var locale: String
    public var appVersion: String

    public init(timeZone: String, locale: String, appVersion: String) {
        self.timeZone = timeZone
        self.locale = locale
        self.appVersion = appVersion
    }

    public static var current: DeviceContext {
        DeviceContext(
            timeZone: TimeZone.current.identifier,
            locale: Locale.current.identifier(.bcp47),
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        )
    }
}

extension Data {
    var lowercaseHex: String {
        let digits = Array("0123456789abcdef".utf8)
        var out = [UInt8]()
        out.reserveCapacity(count * 2)
        for byte in self {
            out.append(digits[Int(byte >> 4)])
            out.append(digits[Int(byte & 0x0f)])
        }
        return String(decoding: out, as: UTF8.self)
    }
}
