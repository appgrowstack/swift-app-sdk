import Foundation
import os

public enum InstallID {

    static let key = "analytics.installID"

    private static let lock = OSAllocatedUnfairLock()

    public static func current(defaults: UserDefaults = .standard) -> String {
        lock.lock()
        defer { lock.unlock() }
        if let stored = defaults.string(forKey: key), UUID(uuidString: stored) != nil {
            return stored
        }
        let made = UUID().uuidString.lowercased()
        defaults.set(made, forKey: key)
        return made
    }

    @discardableResult
    public static func adopt(_ id: String, defaults: UserDefaults = .standard) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard UUID(uuidString: id) != nil else { return false }
        if let stored = defaults.string(forKey: key), UUID(uuidString: stored) != nil {
            return false
        }
        defaults.set(id, forKey: key)
        return true
    }

    public static func reset(defaults: UserDefaults = .standard) {
        lock.lock()
        defer { lock.unlock() }
        defaults.removeObject(forKey: key)
    }
}
