public struct PreviewScreenChoice: Sendable, Hashable, Codable {
    public var experiment: String?
    public var variant: String?
    public var weight: Int?
    public var screen: String

    public init(experiment: String? = nil, variant: String? = nil, weight: Int? = nil, screen: String) {
        self.experiment = experiment
        self.variant = variant
        self.weight = weight
        self.screen = screen
    }

    public static func choices(for screen: PreviewScreenRef, params: [String: String], experiments: [PreviewExperiment]) -> [PreviewScreenChoice] {
        switch screen {
        case .screen(let id):
            return [PreviewScreenChoice(screen: id)]
        case .param(let name):
            let base = params[name].map { [PreviewScreenChoice(screen: $0)] } ?? []
            let varied = experiments.flatMap { experiment in
                experiment.variants.compactMap { variant in
                    variant.screens[name].map { PreviewScreenChoice(experiment: experiment.id, variant: variant.name, weight: variant.weight, screen: $0) }
                }
            }
            return base + varied
        }
    }
}

extension PreviewProject {
    public func choices(for campaign: PreviewCampaign) -> [PreviewScreenChoice] {
        PreviewScreenChoice.choices(for: campaign.screen, params: params, experiments: experiments)
    }
}
