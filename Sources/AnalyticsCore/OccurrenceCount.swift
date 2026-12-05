import Foundation
import os

public enum OccurrenceCount {

    static let prefix = "analytics.count."

    static let adoptedPrefix = "analytics.countAdopted."

    private static let lock = OSAllocatedUnfairLock()

    @discardableResult
    public static func next(_ key: String, defaults: UserDefaults = .standard) -> Int {
        lock.lock()
        defer { lock.unlock() }
        let count = max(0, defaults.integer(forKey: prefix + key)) + 1
        defaults.set(count, forKey: prefix + key)
        return count
    }

    @discardableResult
    public static func adopt(_ key: String, count: Int, defaults: UserDefaults = .standard) -> Int {
        lock.lock()
        defer { lock.unlock() }
        let current = max(0, defaults.integer(forKey: prefix + key))
        guard !defaults.bool(forKey: adoptedPrefix + key) else { return current }
        defaults.set(true, forKey: adoptedPrefix + key)
        let total = current + max(0, count)
        defaults.set(total, forKey: prefix + key)
        return total
    }

    public static func current(_ key: String, defaults: UserDefaults = .standard) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return max(0, defaults.integer(forKey: prefix + key))
    }

    public static func reset(_ key: String, defaults: UserDefaults = .standard) {
        lock.lock()
        defer { lock.unlock() }
        defaults.removeObject(forKey: prefix + key)
    }

    public static func resetAll(defaults: UserDefaults = .standard) {
        lock.lock()
        defer { lock.unlock() }
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            defaults.removeObject(forKey: key)
        }
    }
}
