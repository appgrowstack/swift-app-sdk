import Foundation

public enum ConfigSDK {
    public static let name = "swift-app-config"
    public static let version = "0.20.2"
}

public final class RemoteConfigValues: @unchecked Sendable {
    private static let currentLock = NSLock()
    nonisolated(unsafe) private static var installed: RemoteConfigValues?

    public static var current: RemoteConfigValues? {
        get { currentLock.withLock { installed } }
        set { currentLock.withLock { installed = newValue } }
    }

    private let source: any ConfigSetSource
    private let storage: any ConfigStorage
    private let record: @Sendable (ConfigEvent) -> Void
    private let publicKeys: [ConfigSigningKey]
    private let lock = NSLock()
    public let session: ConfigSession

    public init(
        source: any ConfigSetSource,
        storage: any ConfigStorage = UserDefaultsConfigStorage(),
        bundled: BundledConfigSetSource? = nil,
        context: ConfigContext,
        facts: [String: ConfigJSON] = [:],
        assignment: ConfigAssignment,
        segments: Set<String> = [],
        isInternalDevice: @Sendable () -> Bool = { false },
        now: Date = Date(),
        publicKeys: [ConfigSigningKey] = [],
        record: @escaping @Sendable (ConfigEvent) -> Void
    ) {
        self.source = source
        self.storage = storage
        self.record = record
        let keys = Array(publicKeys.prefix(ConfigSignature.maxKeys))
        self.publicKeys = keys
        var saved = storage.setData
        if let data = saved, !ConfigSignature.verify(data, keys: keys) {
            record(.rejected(key: "_set", reason: .badSignature, setVersion: ConfigJSON.parse(data)?.object?["version"]?.int ?? 0))
            saved = nil
        }
        session = ConfigSession(
            set: saved ?? bundled?.data,
            stored: saved == nil ? nil : bundled?.data,
            facts: context.facts(now: now).merging(facts) { sdk, _ in sdk },
            person: assignment.id,
            assignment: assignment,
            internalDevice: isInternalDevice(),
            segments: segments,
            now: now
        )
        flush()
    }

    public var preview: ConfigPreview {
        get { session.preview }
        set { session.preview = newValue }
    }

    private func flush() {
        for event in session.takeRecords() { record(event) }
    }

    public func read(_ key: String, as type: ConfigFlagType, default defaultValue: ConfigJSON) -> ConfigRead {
        let read = session.read(key, as: type, fallback: defaultValue)
        flush()
        return read
    }

    public func bool(_ key: String, default defaultValue: Bool) -> Bool {
        read(key, as: .bool, default: .bool(defaultValue)).value.bool ?? defaultValue
    }

    public func int(_ key: String, default defaultValue: Int) -> Int {
        read(key, as: .int, default: .int(defaultValue)).value.int ?? defaultValue
    }

    public func double(_ key: String, default defaultValue: Double) -> Double {
        read(key, as: .double, default: .double(defaultValue)).value.number ?? defaultValue
    }

    public func string(_ key: String, default defaultValue: String) -> String {
        read(key, as: .string, default: .string(defaultValue)).value.string ?? defaultValue
    }

    public func json(_ key: String, default defaultValue: ConfigJSON) -> ConfigJSON {
        read(key, as: .json, default: defaultValue).value
    }

    public func text(_ key: String, default defaultValue: String) -> String {
        read(key, as: .text, default: .string(defaultValue)).value.string ?? defaultValue
    }

    public func color(_ key: String, default defaultValue: ConfigColor) -> ConfigColor {
        ConfigColor(read(key, as: .color, default: defaultValue.json).value) ?? defaultValue
    }

    public func expose(_ key: String, surface: ConfigExposureSurface = .param) {
        session.expose(key, surface: surface)
        flush()
    }

    public func expose(_ arm: ConfigExperimentArm, key: String, surface: ConfigExposureSurface) {
        session.expose(arm, key: key, surface: surface)
        flush()
    }

    public func decode<T: Decodable>(_ key: String, as _: T.Type = T.self, default defaultValue: T) -> T {
        let value = read(key, as: .json, default: .null).value
        guard value != .null, let decoded = try? JSONDecoder().decode(T.self, from: value.data()) else { return defaultValue }
        return decoded
    }

    @discardableResult
    public func refresh() async -> Bool {
        let etag = storage.etag
        guard let result = try? await source.fetch(etag: etag) else { return false }
        guard case .fetched(let data, let newTag) = result else { return false }
        guard ConfigSignature.verify(data, keys: publicKeys) else {
            record(.rejected(key: "_set", reason: .badSignature, setVersion: ConfigJSON.parse(data)?.object?["version"]?.int ?? 0))
            return false
        }
        lock.withLock {
            storage.setData = data
            storage.etag = newTag
        }
        return true
    }
}
