import RulesCore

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

    init?(_ json: JSONValue?) {
        guard let object = json?.object, let experiment = object["experiment"]?.string, let variant = object["variant"]?.string,
              let layer = object["layer"]?.string, let propensity = object["propensity"]?.number else { return nil }
        self.init(experiment: experiment, variant: variant, layer: layer, propensity: propensity)
    }
}
