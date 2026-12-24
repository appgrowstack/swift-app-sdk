import AppGrowStackCore
import ConfigCore
import Foundation
import RulesCore

extension AppGrowStack {
    public var configContext: ConfigContext {
        ConfigContext(platform: app.platform, appVersion: app.version, build: app.build, channel: app.channel,
                      lang: app.lang, region: app.region, firstSeenAt: firstSeenAt)
    }

    @discardableResult
    public func startConfig(source: any ConfigSetSource, storage: any ConfigStorage = UserDefaultsConfigStorage(),
                            bundled: BundledConfigSetSource? = nil, facts: [String: JSONValue] = [:], assignment: ConfigAssignment,
                            record: @escaping @Sendable (ConfigEvent) -> Void) -> RemoteConfigValues {
        let config = RemoteConfigValues(source: source, storage: storage, bundled: bundled, context: configContext, facts: facts,
                               assignment: assignment, segments: segments, isInternalDevice: isInternalDevice, now: clock.now(),
                               record: record)
        RemoteConfigValues.current = config
        return config
    }

    public func exposePriceTier(_ config: RemoteConfigValues? = RemoteConfigValues.current) {
        guard let experiment = priceExperiment, priceTier != nil, let config else { return }
        let arm = ConfigExperimentArm(experiment: experiment.experiment, variant: experiment.variant, layer: experiment.layer,
                                      propensity: experiment.propensity)
        config.expose(arm, key: AppGrowStackPriceExperiment.key, surface: .price)
    }
}
