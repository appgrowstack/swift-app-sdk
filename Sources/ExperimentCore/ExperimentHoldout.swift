public struct ExperimentHoldoutSide: Sendable, Hashable {
    public let bucket: Int
    public let side: ExperimentSide

    public init(bucket: Int, side: ExperimentSide) {
        self.bucket = bucket
        self.side = side
    }
}

public enum ExperimentHoldout {
    public static let maxBuckets = 500

    public static func range(from: Int, to: Int) -> ExperimentBuckets? {
        guard to - from <= maxBuckets else { return nil }
        return ExperimentBuckets(from: from, to: to)
    }

    public static func share(_ holdout: ExperimentBuckets?) -> Double {
        guard let holdout else { return 0 }
        return Double(holdout.to - holdout.from) / Double(ExperimentLayer.buckets)
    }

    public static func side(project: String, assignmentID: String, layer: String, holdout: ExperimentBuckets?,
                            internalDevice: Bool) -> ExperimentHoldoutSide {
        let bucket = ExperimentLayer.bucket(project: project, assignmentID: assignmentID, layer: layer)
        let held = !internalDevice && (holdout?.contains(bucket) ?? false)
        return ExperimentHoldoutSide(bucket: bucket, side: held ? .holdout : .treatment)
    }
}

public enum GlobalHoldout {
    public static let layer = "global"
    public static let buckets = ExperimentBuckets(from: 0, to: 50)!

    public static func side(project: String, person: String, internalDevice: Bool) -> ExperimentHoldoutSide {
        ExperimentHoldout.side(project: project, assignmentID: person, layer: layer, holdout: buckets, internalDevice: internalDevice)
    }
}
