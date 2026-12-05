import Foundation

public struct RegisteredDevice: Sendable, Equatable, Codable {
    public var account: String
    public var registration: DeviceRegistration

    public init(account: String, registration: DeviceRegistration) {
        self.account = account
        self.registration = registration
    }
}

@MainActor
public protocol RegistrationStore: AnyObject {
    var token: String? { get set }
    var account: String? { get set }
    var registered: RegisteredDevice? { get set }
    var tokenToUnregister: String? { get set }
}

public final class UserDefaultsRegistrationStore: RegistrationStore {

    private let defaults: UserDefaults
    private let prefix: String

    public init(defaults: UserDefaults = .standard, prefix: String = "RemoteNotifications.") {
        self.defaults = defaults
        self.prefix = prefix
    }

    public var token: String? {
        get { defaults.string(forKey: prefix + "token") }
        set { defaults.set(newValue, forKey: prefix + "token") }
    }

    public var account: String? {
        get { defaults.string(forKey: prefix + "account") }
        set { defaults.set(newValue, forKey: prefix + "account") }
    }

    public var registered: RegisteredDevice? {
        get {
            defaults.data(forKey: prefix + "registered").flatMap { try? JSONDecoder().decode(RegisteredDevice.self, from: $0) }
        }
        set {
            defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: prefix + "registered")
        }
    }

    public var tokenToUnregister: String? {
        get { defaults.string(forKey: prefix + "tokenToUnregister") }
        set { defaults.set(newValue, forKey: prefix + "tokenToUnregister") }
    }
}

public final class InMemoryRegistrationStore: RegistrationStore {
    public var token: String?
    public var account: String?
    public var registered: RegisteredDevice?
    public var tokenToUnregister: String?

    public init(
        token: String? = nil,
        account: String? = nil,
        registered: RegisteredDevice? = nil,
        tokenToUnregister: String? = nil
    ) {
        self.token = token
        self.account = account
        self.registered = registered
        self.tokenToUnregister = tokenToUnregister
    }
}
