package enum CampaignHash {
    public static func hash32(_ input: String) -> UInt32 {
        var hash: UInt32 = 0x811c9dc5
        for unit in input.utf16 {
            hash ^= UInt32(unit)
            hash = hash &* 0x01000193
        }
        hash ^= hash >> 16
        hash = hash &* 0x85ebca6b
        hash ^= hash >> 13
        hash = hash &* 0xc2b2ae35
        hash ^= hash >> 16
        return hash
    }

    public static func unit(project: String, person: String, campaign: String) -> Double {
        Double(hash32("\(project):\(person):\(campaign):holdout")) / 4_294_967_296
    }

    public static func variantIndex(project: String, assignmentID: String, campaign: String, weights: [Int],
                                    internalDevice: Bool) -> Int {
        if internalDevice { return weights.firstIndex { $0 > 0 } ?? 0 }
        return weightedIndex(hash32("\(project):\(assignmentID):\(campaign):variant"), weights: weights)
    }

    static func weightedIndex(_ h: UInt32, weights: [Int]) -> Int {
        let total = UInt64(weights.reduce(0, +))
        var cumulative: UInt64 = 0
        for (index, weight) in weights.enumerated() {
            cumulative += UInt64(weight)
            if weight > 0, UInt64(h) * total < cumulative << 32 { return index }
        }
        return weights.lastIndex { $0 > 0 } ?? 0
    }

    public static let globalHoldout = 0.05

    public static func globalUnit(project: String, person: String) -> Double {
        Double(hash32("\(project):\(person):global_holdout")) / 4_294_967_296
    }

    static func round6(_ value: Double) -> Double {
        (value * 1_000_000).rounded() / 1_000_000
    }

    public static func side(project: String, person: String, campaign: String, holdout: Double,
                            internalDevice: Bool) -> CampaignSide {
        guard !internalDevice, holdout > 0 else { return .treatment }
        return unit(project: project, person: person, campaign: campaign) < holdout ? .holdout : .treatment
    }
}
