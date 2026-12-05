import Foundation

public enum BuildChannel: String, Sendable, CaseIterable, Codable {

    case debug

    case testflight

    case appstore

    public static func resolve(
        isDebugBuild: Bool,
        isSimulator: Bool,
        hasEmbeddedProvisioningProfile: Bool,
        receiptName: String?
    ) -> BuildChannel {
        if isDebugBuild || isSimulator || hasEmbeddedProvisioningProfile { return .debug }
        if receiptName == "sandboxReceipt" { return .testflight }
        return .appstore
    }

    public static let current: BuildChannel = {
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
        return resolve(
            isDebugBuild: isDebugBuild,
            isSimulator: isSimulator,
            hasEmbeddedProvisioningProfile: Bundle.main.path(forResource: "embedded", ofType: "mobileprovision") != nil,
            receiptName: Bundle.main.appStoreReceiptURL?.lastPathComponent
        )
    }()
}
