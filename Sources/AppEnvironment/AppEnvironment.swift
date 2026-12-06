import Foundation
#if canImport(StoreKit)
import StoreKit
#endif

public struct AppEnvironment: Sendable, Hashable, Codable {

    public enum Value: String, Sendable, Hashable, Codable, CaseIterable {
        case production
        case sandbox
    }

    public enum Reason: String, Sendable, Hashable, Codable, CaseIterable {
        case appStore = "app_store"
        case testFlight = "testflight"
        case xcode
        case simulator
        case debugBuild = "debug_build"
        case developmentSigned = "development_signed"
        case playStore = "play_store"
        case playTest = "play_test"
        case debuggable
        case sideloaded
    }

    public enum StoreEnvironment: String, Sendable, Hashable, Codable {
        case production
        case sandbox
        case xcode
    }

    public let reason: Reason

    public init(reason: Reason) {
        self.reason = reason
    }

    public var value: Value {
        switch reason {
        case .appStore, .playStore: .production
        default: .sandbox
        }
    }

    public var isSandbox: Bool { value == .sandbox }

    public var channel: String {
        switch reason {
        case .appStore: "appstore"
        case .testFlight: "testflight"
        case .playStore: "play"
        case .playTest: "play_test"
        case .xcode, .simulator, .debugBuild, .developmentSigned, .debuggable, .sideloaded: "debug"
        }
    }

    public var header: String { "\(value.rawValue)/\(reason.rawValue)" }

    public static func resolve(
        isDebugBuild: Bool,
        isSimulator: Bool,
        hasEmbeddedProvisioningProfile: Bool,
        storeEnvironment: StoreEnvironment?,
        receiptName: String?
    ) -> AppEnvironment {
        if isDebugBuild { return AppEnvironment(reason: .debugBuild) }
        if isSimulator { return AppEnvironment(reason: .simulator) }
        switch storeEnvironment {
        case .production: return AppEnvironment(reason: .appStore)
        case .xcode: return AppEnvironment(reason: .xcode)
        case .sandbox: return AppEnvironment(reason: hasEmbeddedProvisioningProfile ? .developmentSigned : .testFlight)
        case nil: break
        }
        if hasEmbeddedProvisioningProfile { return AppEnvironment(reason: .developmentSigned) }
        if receiptName == "sandboxReceipt" { return AppEnvironment(reason: .testFlight) }
        return AppEnvironment(reason: .appStore)
    }

    public static func storeEnvironment(rawValue: String) -> StoreEnvironment? {
        StoreEnvironment(rawValue: rawValue.lowercased())
    }

    public static var current: AppEnvironment {
        current(store: UserDefaultsAppEnvironmentStore())
    }

    public static func current(store: some AppEnvironmentStore, build: AppBuildFacts = .main) -> AppEnvironment {
        resolve(
            isDebugBuild: build.isDebugBuild,
            isSimulator: build.isSimulator,
            hasEmbeddedProvisioningProfile: build.hasEmbeddedProvisioningProfile,
            storeEnvironment: store.verifiedStoreEnvironment,
            receiptName: build.receiptName
        )
    }

    @discardableResult
    public static func refresh(
        store: some AppEnvironmentStore = UserDefaultsAppEnvironmentStore(),
        build: AppBuildFacts = .main,
        verify: @Sendable () async -> StoreEnvironment? = AppEnvironment.verifiedAppTransactionEnvironment
    ) async -> AppEnvironment {
        if !build.isDebugBuild, !build.isSimulator, let verified = await verify() {
            store.verifiedStoreEnvironment = verified
        }
        return current(store: store, build: build)
    }

    public static func verifiedAppTransactionEnvironment() async -> StoreEnvironment? {
        #if canImport(StoreKit)
        guard let result = try? await AppTransaction.shared, case .verified(let transaction) = result else { return nil }
        return storeEnvironment(rawValue: transaction.environment.rawValue)
        #else
        return nil
        #endif
    }
}

public struct AppBuildFacts: Sendable, Hashable {
    public var isDebugBuild: Bool
    public var isSimulator: Bool
    public var hasEmbeddedProvisioningProfile: Bool
    public var receiptName: String?

    public init(isDebugBuild: Bool, isSimulator: Bool, hasEmbeddedProvisioningProfile: Bool, receiptName: String?) {
        self.isDebugBuild = isDebugBuild
        self.isSimulator = isSimulator
        self.hasEmbeddedProvisioningProfile = hasEmbeddedProvisioningProfile
        self.receiptName = receiptName
    }

    public static var main: AppBuildFacts {
        #if DEBUG
        let isDebugBuild = true
        #else
        let isDebugBuild = false
        #endif
        #if targetEnvironment(simulator)
        let isSimulator = true
        #else
        let isSimulator = false
        #endif
        return AppBuildFacts(
            isDebugBuild: isDebugBuild,
            isSimulator: isSimulator,
            hasEmbeddedProvisioningProfile: Bundle.main.path(forResource: "embedded", ofType: "mobileprovision") != nil,
            receiptName: Bundle.main.appStoreReceiptURL?.lastPathComponent
        )
    }
}

public protocol AppEnvironmentStore: Sendable {
    var verifiedStoreEnvironment: AppEnvironment.StoreEnvironment? { get nonmutating set }
}

public struct UserDefaultsAppEnvironmentStore: AppEnvironmentStore, @unchecked Sendable {
    static let key = "app_environment.verified_store_environment"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var verifiedStoreEnvironment: AppEnvironment.StoreEnvironment? {
        get { defaults.string(forKey: Self.key).flatMap(AppEnvironment.StoreEnvironment.init(rawValue:)) }
        nonmutating set { defaults.set(newValue?.rawValue, forKey: Self.key) }
    }
}
