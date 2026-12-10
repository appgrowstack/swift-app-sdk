import ExperimentCore
import Foundation
import Testing

let casesDirectory = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Cases")

struct SharedVectorTests {
    static func vectors(_ name: String) throws -> [[String: Any]] {
        let data = try Data(contentsOf: casesDirectory.appending(path: "experiment/\(name).json"))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let vectors = try #require(object["vectors"] as? [[String: Any]])
        #expect(!vectors.isEmpty)
        return vectors
    }

    static func uint32(_ value: Any?) -> UInt32? { (value as? NSNumber)?.uint32Value }
    static func double(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
    static func int(_ value: Any?) -> Int? { (value as? NSNumber)?.intValue }

    static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }

    static func rotation(_ experiment: [String: Any]) throws -> ExperimentRotation? {
        guard let raw = experiment["rotation"] as? String else { return nil }
        return ExperimentRotation(period: try #require(ExperimentRotation.Period(rawValue: raw)),
                                  startsAt: try #require((experiment["starts_at"] as? String).flatMap(date)))
    }

    @Test func hash32() throws {
        for vector in try Self.vectors("hash32") {
            let input = try #require(vector["input"] as? String)
            #expect(ExperimentHash.hash32(input) == Self.uint32(vector["hash32"]), "\(input)")
        }
    }

    @Test func variant() throws {
        for vector in try Self.vectors("variant") {
            let input = try #require(vector["input"] as? [String: Any])
            let expect = try #require(vector["expect"] as? [String: Any])
            let project = try #require(input["project"] as? String)
            let id = try #require(input["assignment_id"] as? String)
            let experiment = try #require(input["experiment"] as? String)
            let weights = try #require(input["weights"] as? [NSNumber]).map(\.intValue)
            let internalDevice = input["internal"] as? Bool ?? false
            let key = ExperimentVariant.key(project: project, assignmentID: id, experiment: experiment)
            #expect(key == vector["key"] as? String)
            #expect(ExperimentHash.hash32(key) == Self.uint32(vector["hash32"]))
            #expect(ExperimentHash.round6(ExperimentVariant.unit(project: project, assignmentID: id, experiment: experiment))
                    == Self.double(expect["unit"]))
            let index = ExperimentVariant.index(project: project, assignmentID: id, experiment: experiment, weights: weights,
                                                internalDevice: internalDevice)
            #expect(index == Self.int(expect["index"]), "\(vector["description"] ?? "")")
        }
    }

    @Test func layer() throws {
        for vector in try Self.vectors("layer") {
            let input = try #require(vector["input"] as? [String: Any])
            let project = try #require(input["project"] as? String)
            let id = try #require(input["assignment_id"] as? String)
            let layer = try #require(input["layer"] as? String)
            let key = ExperimentLayer.key(project: project, assignmentID: id, layer: layer)
            #expect(key == vector["key"] as? String)
            #expect(ExperimentHash.hash32(key) == Self.uint32(vector["hash32"]))
            #expect(ExperimentLayer.bucket(project: project, assignmentID: id, layer: layer) == Self.int(vector["bucket"]),
                    "\(vector["description"] ?? "")")
        }
    }

    @Test func assign() throws {
        for vector in try Self.vectors("assign") {
            let input = try #require(vector["input"] as? [String: Any])
            let expect = try #require(vector["expect"] as? [String: Any])
            let assignment = try #require(input["assignment"] as? [String: Any])
            let experiment = try #require(input["experiment"] as? [String: Any])
            let buckets = try (experiment["buckets"] as? [NSNumber]).map {
                try #require(ExperimentBuckets(from: $0[0].intValue, to: $0[1].intValue))
            } ?? .full
            let got = ExperimentAssignment.assign(
                project: try #require(input["project"] as? String),
                assignmentID: try #require(assignment["id"] as? String),
                source: try #require((assignment["source"] as? String).flatMap(AssignmentSource.init(rawValue:))),
                experiment: try #require(experiment["id"] as? String),
                layer: try #require(experiment["layer"] as? String),
                buckets: buckets,
                weights: try #require(experiment["weights"] as? [NSNumber]).map(\.intValue),
                priceTest: experiment["price_test"] as? Bool ?? false,
                rotation: try Self.rotation(experiment),
                now: try (input["now"] as? String).map { try #require(Self.date($0)) } ?? Date(),
                internalDevice: try #require(input["internal"] as? Bool)
            )
            let label = "\(vector["description"] ?? "")"
            #expect(got.bucket == Self.int(expect["bucket"]), "\(label)")
            #expect((got.arm != nil) == (expect["in"] as? Bool), "\(label)")
            if let arm = got.arm {
                #expect(arm.index == Self.int(expect["index"]), "\(label)")
                #expect(arm.propensity == Self.double(expect["propensity"]), "\(label)")
                #expect(arm.pinned == (expect["pinned"] as? Bool), "\(label)")
            }
        }
    }

    @Test func holdout() throws {
        for vector in try Self.vectors("holdout") {
            let input = try #require(vector["input"] as? [String: Any])
            let expect = try #require(vector["expect"] as? [String: Any])
            let project = try #require(input["project"] as? String)
            let id = try #require(input["assignment_id"] as? String)
            let layer = try #require(input["layer"] as? String)
            let holdout = try (input["holdout"] as? [NSNumber]).map {
                try #require(ExperimentHoldout.range(from: $0[0].intValue, to: $0[1].intValue))
            }
            #expect(ExperimentLayer.key(project: project, assignmentID: id, layer: layer) == vector["key"] as? String)
            let got = ExperimentHoldout.side(project: project, assignmentID: id, layer: layer, holdout: holdout,
                                             internalDevice: try #require(input["internal"] as? Bool))
            let label = "\(vector["description"] ?? "")"
            #expect(got.bucket == Self.int(expect["bucket"]), "\(label)")
            #expect(got.side.rawValue == expect["side"] as? String, "\(label)")
        }
    }

    @Test func globalHoldout() throws {
        for vector in try Self.vectors("global-holdout") {
            let input = try #require(vector["input"] as? [String: Any])
            let expect = try #require(vector["expect"] as? [String: Any])
            let project = try #require(input["project"] as? String)
            let person = try #require(input["person_id"] as? String)
            #expect(ExperimentLayer.key(project: project, assignmentID: person, layer: GlobalHoldout.layer) == vector["key"] as? String)
            let got = GlobalHoldout.side(project: project, person: person, internalDevice: try #require(input["internal"] as? Bool))
            let label = "\(vector["description"] ?? "")"
            #expect(got.bucket == Self.int(expect["bucket"]), "\(label)")
            #expect(got.side.rawValue == expect["side"] as? String, "\(label)")
        }
    }
}
