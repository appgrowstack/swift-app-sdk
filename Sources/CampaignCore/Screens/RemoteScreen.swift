import SurfaceCore
import Foundation
import PurchasesCore
import RulesCore

public enum RemoteScreenKind: String, Sendable, Hashable, CaseIterable {
    case paywall
    case fullscreen
    case sheet
    case modal
    case card
    case banner

    public var isInline: Bool { self == .card || self == .banner }
    public var requiresCloseButton: Bool { self == .paywall || self == .fullscreen }
}

public enum RemoteScreenPresentation: String, Sendable, Hashable, CaseIterable {
    case full
    case sheet
    case overlay
}

public enum RemoteScreenClose: String, Sendable, Hashable, CaseIterable {
    case start
    case end

    public enum Corner: String, Sendable, Hashable {
        case topLeft = "top_left"
        case topRight = "top_right"
    }

    public static let rightToLeftLangs: Set<String> = ["ar", "ur", "fa", "he", "iw", "ps", "sd", "ug", "yi", "dv", "ckb"]

    public static func isRightToLeft(_ lang: String) -> Bool {
        let base = lang.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
        return rightToLeftLangs.contains(base)
    }

    public static func corner(_ close: RemoteScreenClose?, lang: String) -> Corner {
        guard let close else { return .topRight }
        let left = (close == .start) != isRightToLeft(lang)
        return left ? .topLeft : .topRight
    }
}

public enum RemoteScreenFallback: Sendable, Hashable {
    case skip
    case screen(String)

    public init?(_ text: String) {
        if text == "skip" { self = .skip; return }
        guard RemoteScreenSpec.isID(text) else { return nil }
        self = .screen(text)
    }

    public var text: String {
        switch self {
        case .skip: "skip"
        case .screen(let id): id
        }
    }
}

public struct RemoteScreenSpec: Sendable, Hashable, Identifiable {
    public let id: String
    public let sha256: String
    public let kind: RemoteScreenKind
    public let minHost: [String: String]
    public let fallback: RemoteScreenFallback
    public let facts: [String]
    public let swipeToClose: Bool
    public let presentation: RemoteScreenPresentation
    public let bytes: Int?
    public let scriptSHA256: String?
    public let close: RemoteScreenClose?
    public let dismissAfterSeconds: Int?
    public let surface: ScreenSurfaceSpec?

    public init(id: String, sha256: String, kind: RemoteScreenKind, minHost: [String: String] = [:],
                fallback: RemoteScreenFallback = .skip, facts: [String] = [], swipeToClose: Bool = true,
                presentation: RemoteScreenPresentation = .full, bytes: Int? = nil, scriptSHA256: String? = nil,
                close: RemoteScreenClose? = nil, dismissAfterSeconds: Int? = nil,
                surface: ScreenSurfaceSpec? = nil) {
        self.id = id
        self.sha256 = sha256.lowercased()
        self.kind = kind
        self.minHost = minHost
        self.fallback = fallback
        self.facts = facts
        self.swipeToClose = swipeToClose
        self.presentation = presentation
        self.bytes = bytes
        self.scriptSHA256 = scriptSHA256
        self.close = close
        self.dismissAfterSeconds = dismissAfterSeconds
        self.surface = surface
    }

    public init?(id: String, json: JSONValue) {
        guard RemoteScreenSpec.isID(id), let object = json.object,
              let sha = object["sha256"]?.string, Self.isSHA256(sha),
              let script = object["script_sha256"]?.string, Self.isScriptHash(script),
              let kind = object["kind"]?.string.flatMap(RemoteScreenKind.init(rawValue:)),
              let fallback = RemoteScreenFallback(object["fallback"]?.string ?? "skip") else { return nil }
        var minHost: [String: String] = [:]
        for (platform, value) in object["min_host"]?.object ?? [:] {
            if let text = value.string { minHost[platform] = text }
        }
        self.init(id: id, sha256: sha, kind: kind, minHost: minHost, fallback: fallback,
                  facts: object["facts"]?.array?.compactMap(\.string) ?? [],
                  swipeToClose: object["dismiss"]?.object?["swipe"]?.bool ?? true,
                  presentation: object["presentation"]?.string.flatMap(RemoteScreenPresentation.init(rawValue:)) ?? .full,
                  bytes: object["bytes"]?.int, scriptSHA256: script,
                  close: object["close"]?.string.flatMap(RemoteScreenClose.init(rawValue:)),
                  dismissAfterSeconds: object["dismiss"]?.object?["after_seconds"]?.int,
                  surface: object["surface"].flatMap(ScreenSurfaceSpec.init(json:)))
    }

    public var isOverlay: Bool { kind == .banner && presentation == .overlay }

    public var isInline: Bool { kind.isInline && !isOverlay }

    public var presentsAsSheet: Bool {
        kind == .sheet || (kind.requiresCloseButton && presentation == .sheet)
    }

    public static func screens(_ json: JSONValue?) -> [String: RemoteScreenSpec] {
        var out: [String: RemoteScreenSpec] = [:]
        for (id, value) in json?.object ?? [:] {
            if let spec = RemoteScreenSpec(id: id, json: value) { out[id] = spec }
        }
        return out
    }

    static func isID(_ text: String) -> Bool {
        (1...60).contains(text.count) && text.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }
    }

    static func isSHA256(_ text: String) -> Bool {
        text.count == 64 && text.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    static func isScriptHash(_ text: String) -> Bool {
        text.count == 44 && text.hasSuffix("=") && Data(base64Encoded: text)?.count == 32
    }
}

public enum RemoteScreenFact: Sendable, Hashable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case date(Date)

    public var json: JSONValue {
        switch self {
        case .string(let value): .string(value)
        case .int(let value): .int(value)
        case .double(let value): .double(value)
        case .bool(let value): .bool(value)
        case .date(let value): .int(Int((value.timeIntervalSince1970 * 1000).rounded()))
        }
    }
}

public struct RemoteScreenRequest: Sendable {
    public var screen: RemoteScreenSpec
    public var screens: [String: RemoteScreenSpec]
    public var placement: String
    public var source: String?
    public var campaign: String?
    public var priceTier: String?
    public var offering: String?
    public var setVersion: Int
    public var assignmentSource: String?
    public var facts: [String: RemoteScreenFact]
    public var inlineHeight: ClosedRange<Double>?
    public var paywall: RemoteScreenPaywallContext?
    public var surface: ScreenSurface?
    package var personTurn: Int?
    package var removal: ScreenRemoval?

    public init(screen: RemoteScreenSpec, screens: [String: RemoteScreenSpec] = [:], placement: String, source: String? = nil, campaign: String? = nil,
                priceTier: String? = nil, offering: String? = nil, setVersion: Int = 0,
                assignmentSource: String? = nil, facts: [String: RemoteScreenFact] = [:], inlineHeight: ClosedRange<Double>? = nil,
                paywall: RemoteScreenPaywallContext? = nil, surface: ScreenSurface? = nil) {
        self.paywall = paywall
        self.surface = surface
        self.screen = screen
        self.screens = screens
        self.placement = placement
        self.source = source
        self.campaign = campaign
        self.priceTier = priceTier
        self.offering = offering
        self.setVersion = setVersion
        self.assignmentSource = assignmentSource
        self.facts = facts
        self.inlineHeight = inlineHeight
    }

    public func with(screen: RemoteScreenSpec) -> RemoteScreenRequest {
        var copy = self
        copy.screen = screen
        return copy
    }

    public var showsCloseButton: Bool { paywall?.closeButton ?? true }
}

public struct RemoteScreenPaywallContext: Sendable, Hashable {
    public var closable: Bool? { closeButton ? nil : false }

    public var gate: PaywallGate
    public var closeButtonSetting: PaywallCloseButton
    public var closeButton: Bool
    public var flowStep: String?
    public var step: RemoteScreenFlowStep?
    public var purchaseOption: PurchaseOption?
    public var offer: RemoteScreenOffer?

    public init(gate: PaywallGate = .none, closeButtonSetting: PaywallCloseButton = .always, closeButton: Bool = true, flowStep: String? = nil,
                step: RemoteScreenFlowStep? = nil, purchaseOption: PurchaseOption? = nil, offer: RemoteScreenOffer? = nil) {
        self.offer = offer
        self.gate = gate
        self.closeButtonSetting = closeButtonSetting
        self.closeButton = closeButton
        self.flowStep = flowStep
        self.step = step
        self.purchaseOption = purchaseOption
    }
}

public enum RemoteScreenResult: String, Sendable, Hashable {
    case purchased
    case closed
    case skipped
}

public enum RemoteScreenCloseHow: String, Sendable, Hashable {
    case closeButton = "close_button"
    case swipe
    case action
    case purchased
}

public enum RemoteScreenFailure: String, Sendable, Hashable, CaseIterable, Error {
    case hostTooOld = "host_too_old"
    case bundleMissing = "bundle_missing"
    case hashMismatch = "hash_mismatch"
    case timeout
    case bridgeError = "bridge_error"
    case noProducts = "no_products"
}
