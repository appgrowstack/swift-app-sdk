import ConfigCore
import Foundation

public struct AppGrowStackPriceExperiment: Sendable, Hashable, Codable {
    public let experiment: String
    public let variant: String
    public let layer: String
    public let propensity: Double

    public init(experiment: String, variant: String, layer: String, propensity: Double) {
        self.experiment = experiment
        self.variant = variant
        self.layer = layer
        self.propensity = propensity
    }

    public static let key = "pricing.tier"

    public var arm: ConfigExperimentArm {
        ConfigExperimentArm(experiment: experiment, variant: variant, layer: layer, propensity: propensity)
    }

    init?(_ json: Any?) {
        guard let object = json as? [String: Any], let experiment = object["experiment"] as? String,
              let variant = object["variant"] as? String, let layer = object["layer"] as? String,
              let propensity = (object["propensity"] as? NSNumber)?.doubleValue else { return nil }
        self.init(experiment: experiment, variant: variant, layer: layer, propensity: propensity)
    }
}

extension AppGrowStack {
    public var configContext: ConfigContext {
        ConfigContext(platform: app.platform, appVersion: app.version, build: app.build, channel: app.channel.rawValue,
                      lang: app.lang, region: app.region, firstSeenAt: firstSeenAt)
    }

    @discardableResult
    public func startConfig(source: any ConfigSetSource, storage: any ConfigStorage = UserDefaultsConfigStorage(),
                            bundled: BundledConfigSetSource? = nil, facts: [String: ConfigJSON] = [:], assignment: ConfigAssignment,
                            publicKeys: [ConfigSigningKey] = [], record: @escaping @Sendable (ConfigEvent) -> Void) -> RemoteConfigValues {
        let config = RemoteConfigValues(source: source, storage: storage, bundled: bundled, context: configContext, facts: facts,
                               assignment: assignment, segments: segments, isInternalDevice: isInternalDevice, now: clock(),
                               publicKeys: publicKeys, record: record)
        RemoteConfigValues.current = config
        return config
    }

    public var priceExperiment: AppGrowStackPriceExperiment? { segmentStore.membership?.priceExperiment }

    public func exposePriceTier(_ config: RemoteConfigValues? = RemoteConfigValues.current) {
        guard let experiment = priceExperiment, priceTier != nil, let config else { return }
        config.expose(experiment.arm, key: AppGrowStackPriceExperiment.key, surface: .price)
    }
}
