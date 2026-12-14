import Foundation
#if os(iOS) || os(visionOS)
import UIKit
#endif

public enum LinkOpenKind: String, Codable, Sendable, Hashable {
    case app
    case deferred
}

public struct PendingLink: Codable, Sendable, Hashable {
    public var destination: AppRouteDestination
    public var kind: LinkOpenKind
    public var code: String?

    public init(destination: AppRouteDestination, kind: LinkOpenKind, code: String? = nil) {
        self.destination = destination
        self.kind = kind
        self.code = code
    }
}

public struct AppLinksState: Codable, Sendable, Equatable {
    public var pending: PendingLink?
    public var deferredTaken = false
    public var pasteOffered = false
    public var lastLinkRoute: String?
    public var lastLinkChannel: String?
    public var lastLinkOpenedAt: Date?

    public init() {}
}

public protocol AppLinksStorage: Sendable {
    func load() -> AppLinksState
    func save(_ state: AppLinksState)
}

public final class MemoryAppLinksStorage: AppLinksStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var state: AppLinksState

    public init(_ state: AppLinksState = AppLinksState()) {
        self.state = state
    }

    public func load() -> AppLinksState { lock.withLock { state } }
    public func save(_ state: AppLinksState) { lock.withLock { self.state = state } }
}

public struct UserDefaultsAppLinksStorage: AppLinksStorage, @unchecked Sendable {
    private let defaults: UserDefaults
    private let key = "app_links.routes.state"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> AppLinksState {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(AppLinksState.self, from: $0) } ?? AppLinksState()
    }

    public func save(_ state: AppLinksState) {
        defaults.set(try? JSONEncoder().encode(state), forKey: key)
    }
}

public enum LinkEventValue: Sendable, Hashable {
    case string(String)
    case bool(Bool)
}

public struct LinkEvent: Sendable, Hashable {
    public let name: String
    public let parameters: [String: LinkEventValue]

    public init(name: String, parameters: [String: LinkEventValue] = [:]) {
        self.name = name
        self.parameters = parameters
    }
}

public enum LinkFactValue: Sendable, Hashable {
    case string(String)
    case int(Int)
}

public protocol LinkClipboard: Sendable {
    func hasWebURL() async -> Bool
}

public struct SystemLinkClipboard: LinkClipboard {
    public init() {}

    public func hasWebURL() async -> Bool {
        #if os(iOS) || os(visionOS)
        guard UIPasteboard.general.hasURLs || UIPasteboard.general.hasStrings else { return false }
        let patterns = try? await UIPasteboard.general.detectedPatterns(for: [\UIPasteboard.DetectedValues.probableWebURL])
        return patterns?.contains(\UIPasteboard.DetectedValues.probableWebURL) ?? false
        #else
        return false
        #endif
    }
}
