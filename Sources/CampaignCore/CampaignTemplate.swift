import Foundation

public enum CampaignTemplate {
    public struct TrialOffer: CampaignPlacement {
        public static let name = "trial_offer"
        public static let fields: [String: CampaignField] = [
            "headline": .text(maxChars: 24), "body": .text(maxChars: 120),
            "primary_label": .text(maxChars: 24), "secondary_label": .text(maxChars: 12),
            "image": .image(),
        ]

        public struct Values: Decodable, Sendable, Equatable {
            public let headline: String
            public let body: String
            public let primaryLabel: String
            public let secondaryLabel: String
            public let image: CampaignImage?
        }
    }

    public struct ReviewAsk: CampaignPlacement {
        public static let name = "review_ask"
        public static let kind: CampaignPlacementKind = .system
        public static let fields: [String: CampaignField] = [:]

        public struct Values: Decodable, Sendable, Equatable {}
    }

    public struct WhatsNew: CampaignPlacement {
        public static let name = "whats_new"
        public static let fields: [String: CampaignField] = [
            "headline": .text(maxChars: 20), "body": .text(maxChars: 60),
            "image": .image(), "primary_label": .text(required: false, maxChars: 16),
        ]

        public struct Values: Decodable, Sendable, Equatable {
            public let headline: String
            public let body: String
            public let image: CampaignImage?
            public let primaryLabel: String?
        }
    }

    public struct CrossPromo: CampaignPlacement {
        public static let name = "cross_promo"
        public static let fields: [String: CampaignField] = [
            "headline": .text(maxChars: 24), "body": .text(maxChars: 80),
            "icon": .image(required: true), "primary_label": .text(maxChars: 16),
            "secondary_label": .text(required: false, maxChars: 12),
        ]

        public struct Values: Decodable, Sendable, Equatable {
            public let headline: String
            public let body: String
            public let icon: CampaignImage
            public let primaryLabel: String
            public let secondaryLabel: String?
        }
    }

    public struct Survey: CampaignPlacement {
        public static let name = "survey"
        public static let kind: CampaignPlacementKind = .sheet
        public static let fields: [String: CampaignField] = [
            "question": .text(maxChars: 60),
            "choice_1": .text(maxChars: 24), "choice_2": .text(maxChars: 24),
            "choice_3": .text(required: false, maxChars: 24), "choice_4": .text(required: false, maxChars: 24),
            "choice_5": .text(required: false, maxChars: 24), "choice_6": .text(required: false, maxChars: 24),
            "scale": .int(), "free_text": .bool(), "free_text_hint": .text(required: false, maxChars: 40),
        ]

        public struct Values: Decodable, Sendable, Equatable {
            public let question: String
            public let choice1: String
            public let choice2: String
            public let choice3: String?
            public let choice4: String?
            public let choice5: String?
            public let choice6: String?
            public let scale: Int?
            public let freeText: Bool?
            public let freeTextHint: String?

            public var choices: [(id: String, label: String?)] {
                if let scale {
                    return (0...max(0, scale)).map { n -> (id: String, label: String?) in
                        (id: String(n), label: n == 0 ? choice1 : n == scale ? choice2 : nil)
                    }
                }
                let labels: [String?] = [choice1, choice2, choice3, choice4, choice5, choice6]
                return labels.enumerated().compactMap { index, label -> (id: String, label: String?)? in
                    guard let label else { return nil }
                    return (id: "choice_\(index + 1)", label: label)
                }
            }

            public var asksForText: Bool { freeText == true }
        }
    }

    public static func placement(for type: CampaignType) -> (any CampaignPlacement.Type)? {
        switch type {
        case .trialOffer: TrialOffer.self
        case .reviewAsk: ReviewAsk.self
        case .whatsNew: WhatsNew.self
        case .crossPromo: CrossPromo.self
        case .survey: Survey.self
        case .custom, .screen: nil
        }
    }

    public static func actions(for type: CampaignType) -> [String: [String: CampaignArgument]] {
        switch type {
        case .trialOffer: [CampaignAction.startTrialName: [:]]
        case .reviewAsk: [CampaignAction.requestReviewName: [:]]
        case .crossPromo: [CampaignAction.openStorePageName: ["target": CampaignArgument(.string, required: true)]]
        case .survey: [CampaignAction.submitAnswerName: [:]]
        case .whatsNew, .custom, .screen: [:]
        }
    }
}

extension CampaignAction {
    public static let startTrialName = "start_trial"
    public static let requestReviewName = "request_review"
    public static let openStorePageName = "open_store_page"
    public static let submitAnswerName = "submit_answer"

    public static func submitAnswer(_ sent: @escaping @MainActor @Sendable (CampaignActionRequest) async -> Void = { _ in }) -> Self {
        CampaignAction(submitAnswerName) { request in
            await sent(request)
            return .completed
        }
    }

    public static func startTrial(
        _ run: @escaping @MainActor @Sendable (CampaignActionRequest) async -> CampaignActionResult
    ) -> Self {
        CampaignAction(startTrialName, run: run)
    }

    public static func requestReview(_ request: @escaping @MainActor @Sendable () async -> Void) -> Self {
        CampaignAction(requestReviewName) { _ in
            await request()
            return .completed
        }
    }

    public static func openStorePage(
        providerToken: String? = nil,
        open: @escaping @MainActor @Sendable (URL) async -> Bool
    ) -> Self {
        CampaignAction(openStorePageName, arguments: ["target": CampaignArgument(.string, required: true)]) { request in
            guard let target = request.target,
                  let url = storePageURL(for: target, campaign: request.campaign, providerToken: providerToken)
            else { return .failed }
            return await open(url) ? .completed : .failed
        }
    }

    public static func storePageURL(for target: CampaignTarget, campaign: String, providerToken: String?) -> URL? {
        guard let id = target.appStoreID else { return nil }
        var components = URLComponents(string: "https://apps.apple.com/app/id\(id)")
        var items: [URLQueryItem] = []
        if let providerToken { items.append(URLQueryItem(name: "pt", value: providerToken)) }
        items.append(URLQueryItem(name: "ct", value: campaign))
        items.append(URLQueryItem(name: "mt", value: "8"))
        components?.queryItems = items
        return components?.url
    }
}
