import Foundation

public enum AssignmentSource: String, Sendable, Hashable, CaseIterable {
    case appTransaction = "app_transaction"
    case androidID = "android_id"
    case installID = "install_id"
}

public struct ExperimentBuckets: Sendable, Hashable {
    public let from: Int
    public let to: Int

    public static let full = ExperimentBuckets(uncheckedFrom: 0, to: ExperimentLayer.buckets)

    public init?(from: Int, to: Int) {
        guard from >= 0, from < to, to <= ExperimentLayer.buckets else { return nil }
        self.from = from
        self.to = to
    }

    private init(uncheckedFrom from: Int, to: Int) {
        self.from = from
        self.to = to
    }

    public func contains(_ bucket: Int) -> Bool {
        bucket >= from && bucket < to
    }

    public func overlaps(_ other: ExperimentBuckets) -> Bool {
        from < other.to && other.from < to
    }
}

public enum ExperimentLayer {
    public static let buckets = 1000

    public static func isName(_ name: String) -> Bool {
        name.wholeMatch(of: /^[a-z0-9_-]{1,40}$/) != nil
    }

    public static func key(project: String, assignmentID: String, layer: String) -> String {
        "\(project):\(assignmentID):\(layer):layer"
    }

    public static func bucket(project: String, assignmentID: String, layer: String) -> Int {
        Int((UInt64(ExperimentHash.hash32(key(project: project, assignmentID: assignmentID, layer: layer))) * UInt64(buckets)) >> 32)
    }
}

public enum ExperimentVariant {
    public static func key(project: String, assignmentID: String, experiment: String) -> String {
        "\(project):\(assignmentID):\(experiment):variant"
    }

    public static func unit(project: String, assignmentID: String, experiment: String) -> Double {
        ExperimentHash.unit(key(project: project, assignmentID: assignmentID, experiment: experiment))
    }

    public static func index(project: String, assignmentID: String, experiment: String, weights: [Int], internalDevice: Bool) -> Int {
        if internalDevice { return 0 }
        let h = UInt64(ExperimentHash.hash32(key(project: project, assignmentID: assignmentID, experiment: experiment)))
        let total = UInt64(weights.reduce(0, +))
        var cumulative: UInt64 = 0
        for (i, weight) in weights.enumerated() {
            cumulative += UInt64(weight)
            if h * total < cumulative << 32 { return i }
        }
        return weights.count - 1
    }

    public static func propensity(weights: [Int], index: Int, internalDevice: Bool) -> Double {
        if internalDevice { return index == 0 ? 1 : 0 }
        let total = weights.reduce(0, +)
        guard total > 0, weights.indices.contains(index) else { return 0 }
        return ExperimentHash.round6(Double(weights[index]) / Double(total))
    }
}

public struct ExperimentRotation: Sendable, Hashable {
    public enum Period: String, Sendable, Hashable, CaseIterable {
        case weekly

        public var seconds: TimeInterval {
            switch self {
            case .weekly: 7 * 24 * 60 * 60
            }
        }
    }

    public let period: Period
    public let startsAt: Date

    public init(period: Period, startsAt: Date) {
        self.period = period
        self.startsAt = startsAt
    }

    public func round(at now: Date) -> Int {
        max(0, Int((now.timeIntervalSince(startsAt) / period.seconds).rounded(.down)))
    }

    public func index(at now: Date, arms: Int) -> Int {
        round(at: now) % arms
    }
}

public struct ExperimentArm: Sendable, Hashable {
    public let index: Int
    public let propensity: Double
    public let pinned: Bool

    public init(index: Int, propensity: Double, pinned: Bool) {
        self.index = index
        self.propensity = propensity
        self.pinned = pinned
    }
}

public struct ExperimentAssignment: Sendable, Hashable {
    public let bucket: Int
    public let arm: ExperimentArm?

    public init(bucket: Int, arm: ExperimentArm?) {
        self.bucket = bucket
        self.arm = arm
    }

    public static func assign(project: String, assignmentID: String, source: AssignmentSource, experiment: String, layer: String,
                              buckets: ExperimentBuckets = .full, weights: [Int], priceTest: Bool = false,
                              rotation: ExperimentRotation? = nil, now: Date = Date(), internalDevice: Bool) -> ExperimentAssignment {
        let bucket = ExperimentLayer.bucket(project: project, assignmentID: assignmentID, layer: layer)
        if internalDevice { return ExperimentAssignment(bucket: bucket, arm: ExperimentArm(index: 0, propensity: 1, pinned: true)) }
        guard buckets.contains(bucket) else { return ExperimentAssignment(bucket: bucket, arm: nil) }
        if priceTest, source == .installID {
            return ExperimentAssignment(bucket: bucket, arm: ExperimentArm(index: 0, propensity: 1, pinned: true))
        }
        if let rotation {
            return ExperimentAssignment(bucket: bucket,
                                        arm: ExperimentArm(index: rotation.index(at: now, arms: weights.count), propensity: 1, pinned: false))
        }
        let index = ExperimentVariant.index(project: project, assignmentID: assignmentID, experiment: experiment, weights: weights,
                                            internalDevice: false)
        let propensity = ExperimentVariant.propensity(weights: weights, index: index, internalDevice: false)
        return ExperimentAssignment(bucket: bucket, arm: ExperimentArm(index: index, propensity: propensity, pinned: false))
    }
}
