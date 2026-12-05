import Foundation
#if canImport(AdServices)
import AdServices
#endif

public enum AttributionResolution: Sendable, Equatable {
    case decided(Attribution)
    case retryLater
    case rejected
}

public protocol AttributionResolving: Sendable {
    func resolve(_ request: AttributionRequest) async -> AttributionResolution
}

public protocol AttributionStorage: Sendable {
    var firstOpenAt: Int64? { get nonmutating set }
    var openedURL: String? { get nonmutating set }
    var attribution: Attribution? { get nonmutating set }
    var isFinished: Bool { get nonmutating set }
    var attempts: Int { get nonmutating set }
}

public struct UserDefaultsAttributionStorage: AttributionStorage, @unchecked Sendable {
    private let defaults: UserDefaults
    private let prefix = "app_links.attribution."

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var firstOpenAt: Int64? {
        get { (defaults.object(forKey: prefix + "first_open_at") as? NSNumber)?.int64Value }
        nonmutating set { defaults.set(newValue.map { NSNumber(value: $0) }, forKey: prefix + "first_open_at") }
    }

    public var openedURL: String? {
        get { defaults.string(forKey: prefix + "opened_url") }
        nonmutating set { defaults.set(newValue, forKey: prefix + "opened_url") }
    }

    public var attribution: Attribution? {
        get { defaults.data(forKey: prefix + "answer").flatMap { try? JSONDecoder().decode(Attribution.self, from: $0) } }
        nonmutating set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: prefix + "answer") }
    }

    public var isFinished: Bool {
        get { defaults.bool(forKey: prefix + "finished") }
        nonmutating set { defaults.set(newValue, forKey: prefix + "finished") }
    }

    public var attempts: Int {
        get { defaults.integer(forKey: prefix + "attempts") }
        nonmutating set { defaults.set(newValue, forKey: prefix + "attempts") }
    }
}

public protocol AppleAdsTokenSource: Sendable {
    func token() async -> String?
}

public struct AdServicesTokenSource: AppleAdsTokenSource {
    public init() {}

    public func token() async -> String? {
        #if canImport(AdServices) && !targetEnvironment(simulator)
        return try? AAAttribution.attributionToken()
        #else
        return nil
        #endif
    }
}
