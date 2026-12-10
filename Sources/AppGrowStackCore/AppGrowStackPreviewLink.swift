import Foundation

public struct AppGrowStackPreviewLink: Sendable, Hashable {
    public struct Campaign: Sendable, Hashable {
        public let campaign: String
        public let screen: String?

        public init(campaign: String, screen: String? = nil) {
            self.campaign = campaign
            self.screen = screen
        }
    }

    public struct Experiment: Sendable, Hashable {
        public let experiment: String
        public let variant: String

        public init(experiment: String, variant: String) {
            self.experiment = experiment
            self.variant = variant
        }
    }

    public static let path = "/app/preview/"
    static let experimentKey = "experiment"

    public let campaigns: [Campaign]
    public let experiments: [Experiment]

    public init(campaigns: [Campaign] = [], experiments: [Experiment] = []) {
        self.campaigns = campaigns
        self.experiments = experiments
    }

    public var variants: [String: String] {
        Dictionary(experiments.map { ($0.experiment, $0.variant) }, uniquingKeysWith: { first, _ in first })
    }

    public static func parse(_ url: URL) -> AppGrowStackPreviewLink? {
        guard url.scheme?.lowercased() == "https" else { return nil }
        let raw = url.path(percentEncoded: true)
        guard raw.hasPrefix(path) else { return nil }
        let encoded = raw.dropFirst(path.count)
        guard !encoded.contains("/"), let payload = String(encoded).removingPercentEncoding else { return nil }
        return parse(payload: payload)
    }

    public static func parse(payload: String) -> AppGrowStackPreviewLink? {
        var campaigns: [Campaign] = []
        var experiments: [Experiment] = []
        for item in payload.split(separator: ",", omittingEmptySubsequences: false) {
            let parts = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let key = parts.first, isID(key) else { continue }
            if key == experimentKey {
                let pair = parts.count == 2 ? parts[1].split(separator: ":", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) } : []
                guard pair.count == 2, isID(pair[0]), isID(pair[1]) else { continue }
                experiments.append(Experiment(experiment: pair[0], variant: pair[1]))
            } else if parts.count == 1 {
                campaigns.append(Campaign(campaign: key))
            } else if isID(parts[1]) {
                campaigns.append(Campaign(campaign: key, screen: parts[1]))
            }
        }
        guard !campaigns.isEmpty || !experiments.isEmpty else { return nil }
        return AppGrowStackPreviewLink(campaigns: campaigns, experiments: experiments)
    }

    static func isID(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 128 && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }
}

public final class AppGrowStackPreviewBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: AppGrowStackPreviewLink?
    private var listeners: [@Sendable (AppGrowStackPreviewLink) -> Void] = []

    public init() {}

    var link: AppGrowStackPreviewLink? { lock.withLock { stored } }

    func set(_ link: AppGrowStackPreviewLink) {
        let current = lock.withLock {
            stored = link
            return listeners
        }
        current.forEach { $0(link) }
    }

    func listen(_ listener: @escaping @Sendable (AppGrowStackPreviewLink) -> Void) {
        let current = lock.withLock {
            listeners.append(listener)
            return stored
        }
        if let current { listener(current) }
    }
}

extension AppGrowStack {
    public var previewLink: AppGrowStackPreviewLink? { previewBox.link }

    @discardableResult
    public func handlePreview(url: URL) -> Bool {
        guard app.environment.isSandbox, let link = AppGrowStackPreviewLink.parse(url) else { return false }
        previewBox.set(link)
        return true
    }

    public func onPreview(_ listener: @escaping @Sendable (AppGrowStackPreviewLink) -> Void) {
        previewBox.listen(listener)
    }
}
