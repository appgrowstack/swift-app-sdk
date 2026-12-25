import Foundation
import RulesCore

public struct PreviewCatalog: Sendable, Hashable, Codable {
    public var org: String
    public var projects: [PreviewProject]
    public var patterns: [PreviewPattern]

    public init(org: String, projects: [PreviewProject], patterns: [PreviewPattern]) {
        self.org = org
        self.projects = projects
        self.patterns = patterns
    }
}

public enum PreviewStageName: String, Sendable, Hashable, Codable, CaseIterable {
    case sandbox
    case production
}

public struct PreviewProject: Sendable, Hashable, Codable, Identifiable {
    public var project: String
    public var name: String
    public var publicKey: String?
    public var themeCSS: PreviewThemeCSS?
    public var stages: PreviewStages
    public var screens: [PreviewScreen]
    public var params: [String: String]
    public var experiments: [PreviewExperiment]
    public var notices: [PreviewNotice]

    public var id: String { project }

    enum CodingKeys: String, CodingKey {
        case project, name, stages, screens, params, experiments, notices
        case publicKey = "public_key"
        case themeCSS = "theme_css"
    }

    public init(project: String, name: String, publicKey: String? = nil, themeCSS: PreviewThemeCSS? = nil, stages: PreviewStages = PreviewStages(),
                screens: [PreviewScreen] = [], params: [String: String] = [:], experiments: [PreviewExperiment] = [], notices: [PreviewNotice] = []) {
        self.project = project
        self.name = name
        self.publicKey = publicKey
        self.themeCSS = themeCSS
        self.stages = stages
        self.screens = screens
        self.params = params
        self.experiments = experiments
        self.notices = notices
    }

    public func screens(_ id: String) -> [PreviewScreen] {
        screens.filter { $0.screen == id }
    }
}

public struct PreviewThemeCSS: Sendable, Hashable, Codable {
    public var base: String
    public var variants: [String: String]

    public init(base: String, variants: [String: String] = [:]) {
        self.base = base
        self.variants = variants
    }
}

public struct PreviewStages: Sendable, Hashable, Codable {
    public var sandbox: PreviewStage?
    public var production: PreviewStage?

    public init(sandbox: PreviewStage? = nil, production: PreviewStage? = nil) {
        self.sandbox = sandbox
        self.production = production
    }

    public subscript(name: PreviewStageName) -> PreviewStage? {
        switch name {
        case .sandbox: sandbox
        case .production: production
        }
    }
}

public struct PreviewStage: Sendable, Hashable, Codable {
    public var version: Int
    public var campaigns: [PreviewCampaign]

    public init(version: Int, campaigns: [PreviewCampaign]) {
        self.version = version
        self.campaigns = campaigns
    }
}

public struct PreviewCampaign: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var title: String
    public var placements: [String]
    public var screen: PreviewScreenRef

    public init(id: String, title: String, placements: [String], screen: PreviewScreenRef) {
        self.id = id
        self.title = title
        self.placements = placements
        self.screen = screen
    }
}

public enum PreviewScreenRef: Sendable, Hashable, Codable {
    case screen(String)
    case param(String)

    private struct Param: Codable { var param: String }

    public init(from decoder: any Decoder) throws {
        let single = try decoder.singleValueContainer()
        if let id = try? single.decode(String.self) {
            self = .screen(id)
        } else {
            self = .param(try single.decode(Param.self).param)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var single = encoder.singleValueContainer()
        switch self {
        case .screen(let id): try single.encode(id)
        case .param(let name): try single.encode(Param(param: name))
        }
    }
}

public struct PreviewBundle: Sendable, Hashable, Codable {
    public struct Dismiss: Sendable, Hashable, Codable {
        public var swipe: Bool?
    }

    public var kind: String
    public var minHost: [String: String]
    public var fallback: String
    public var facts: [String]
    public var sha256: String
    public var bytes: Int
    public var scriptSHA256: String
    public var dismiss: Dismiss?
    public var presentation: String?
    public var close: String?
    public var surface: JSONValue?

    enum CodingKeys: String, CodingKey {
        case kind, fallback, facts, sha256, bytes, dismiss, presentation, close, surface
        case minHost = "min_host"
        case scriptSHA256 = "script_sha256"
    }

    public init(kind: String, minHost: [String: String] = [:], fallback: String = "skip", facts: [String] = [], sha256: String, bytes: Int,
                scriptSHA256: String, dismiss: Dismiss? = nil, presentation: String? = nil, close: String? = nil,
                surface: JSONValue? = nil) {
        self.kind = kind
        self.minHost = minHost
        self.fallback = fallback
        self.facts = facts
        self.sha256 = sha256
        self.bytes = bytes
        self.scriptSHA256 = scriptSHA256
        self.dismiss = dismiss
        self.presentation = presentation
        self.close = close
        self.surface = surface
    }
}

public struct PreviewScreen: Sendable, Hashable, Codable {
    public var screen: String
    public var bundle: PreviewBundle
    public var pattern: String?
    public var fixture: JSONValue?
    public var stages: [PreviewStageName]

    public init(screen: String, bundle: PreviewBundle, pattern: String? = nil, fixture: JSONValue? = nil, stages: [PreviewStageName]) {
        self.screen = screen
        self.bundle = bundle
        self.pattern = pattern
        self.fixture = fixture
        self.stages = stages
    }
}

public struct PreviewExperiment: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var variants: [PreviewVariant]

    public init(id: String, variants: [PreviewVariant]) {
        self.id = id
        self.variants = variants
    }
}

public struct PreviewVariant: Sendable, Hashable, Codable {
    public var name: String
    public var weight: Int
    public var screens: [String: String]

    public init(name: String, weight: Int, screens: [String: String]) {
        self.name = name
        self.weight = weight
        self.screens = screens
    }
}

public struct PreviewNotice: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var kind: String
    public var importance: String
    public var text: [String: JSONValue]
    public var image: JSONValue?
    public var link: JSONValue?

    public init(id: String, kind: String, importance: String, text: [String: JSONValue], image: JSONValue? = nil, link: JSONValue? = nil) {
        self.id = id
        self.kind = kind
        self.importance = importance
        self.text = text
        self.image = image
        self.link = link
    }
}

public struct PreviewPattern: Sendable, Hashable, Codable, Identifiable {
    public struct Example: Sendable, Hashable, Codable, Identifiable {
        public var id: String
        public var fixture: JSONValue
    }

    public var pattern: String
    public var kind: String
    public var title: String
    public var sha256: String
    public var bytes: Int
    public var scriptSHA256: String
    public var examples: [Example]

    public var id: String { pattern }

    enum CodingKeys: String, CodingKey {
        case pattern, kind, title, sha256, bytes, examples
        case scriptSHA256 = "script_sha256"
    }

    public init(pattern: String, kind: String, title: String, sha256: String, bytes: Int, scriptSHA256: String, examples: [Example]) {
        self.pattern = pattern
        self.kind = kind
        self.title = title
        self.sha256 = sha256
        self.bytes = bytes
        self.scriptSHA256 = scriptSHA256
        self.examples = examples
    }
}

extension PreviewCatalog {
    public static func decode(_ data: Data) throws -> PreviewCatalog {
        try JSONDecoder().decode(PreviewCatalog.self, from: data)
    }
}
