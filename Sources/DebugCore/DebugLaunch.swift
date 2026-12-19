import Foundation

public struct DebugLaunchKeys: Sendable, Hashable {
    public let openArgument: String
    public let scenarioArgument: String
    public let scenarioEnvironment: String
    public let previewArgument: String

    public init(openArgument: String, scenarioArgument: String, scenarioEnvironment: String, previewArgument: String) {
        self.openArgument = openArgument
        self.scenarioArgument = scenarioArgument
        self.scenarioEnvironment = scenarioEnvironment
        self.previewArgument = previewArgument
    }
}

public struct DebugLaunch: Sendable, Hashable {
    public let opensMenu: Bool
    public let scenario: String?
    public let preview: String?

    public init(opensMenu: Bool = false, scenario: String? = nil, preview: String? = nil) {
        self.opensMenu = opensMenu
        self.scenario = scenario
        self.preview = preview
    }

    public static let none = DebugLaunch()

    public static func read(arguments: [String], environment: [String: String], keys: DebugLaunchKeys) -> DebugLaunch {
        func value(after key: String) -> String? {
            guard let index = arguments.firstIndex(of: key), arguments.indices.contains(index + 1) else { return nil }
            let next = arguments[index + 1]
            return next.hasPrefix("-") ? nil : next
        }
        let opens: Bool
        if let index = arguments.firstIndex(of: keys.openArgument) {
            let next = arguments.indices.contains(index + 1) ? arguments[index + 1].uppercased() : ""
            opens = !["NO", "FALSE", "0"].contains(next)
        } else {
            opens = false
        }
        let scenario = value(after: keys.scenarioArgument) ?? environment[keys.scenarioEnvironment].flatMap { $0.isEmpty ? nil : $0 }
        return DebugLaunch(opensMenu: opens, scenario: scenario, preview: value(after: keys.previewArgument))
    }
}

public enum DebugLink: Sendable, Hashable {
    case open
    case preview
    case ownerClaim

    public static let openPath = "/app/debug"
    public static let previewPath = "/app/preview/"
    public static let ownerClaimPath = "/app/owner-claim/"

    public init?(_ url: URL) {
        guard url.scheme?.lowercased() == "https" else { return nil }
        let path = url.path(percentEncoded: true)
        if path == Self.openPath || path == Self.openPath + "/" {
            self = .open
        } else if path.hasPrefix(Self.previewPath) {
            self = .preview
        } else if path.hasPrefix(Self.ownerClaimPath) {
            self = .ownerClaim
        } else {
            return nil
        }
    }
}
