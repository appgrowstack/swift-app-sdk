import Foundation
import RulesCore

public struct RemoteScreenHeldKey: Sendable, Hashable {
    public let sha256: String
    public let lang: String
    public let offering: String?

    public init(sha256: String, lang: String, offering: String?) {
        self.sha256 = sha256
        self.lang = lang
        self.offering = offering
    }

    public init(_ request: RemoteScreenRequest, lang: String) {
        self.init(sha256: request.screen.sha256, lang: lang, offering: request.offering)
    }
}

public enum RemoteScreenRender: String, Sendable, Hashable, CaseIterable {
    case prepared
    case opened
    case fallback
}

public enum RemoteScreenHeldMiss: String, Sendable, Hashable, CaseIterable {
    case none
    case keyMismatch = "key_mismatch"
    case evicted
    case staleSet = "stale_set"
    case failed
    case notPrepared = "not_prepared"
}

public enum RemoteScreenFallbackReason: String, Sendable, Hashable, CaseIterable {
    case notReady = "not_ready"
    case failed
    case noPresenter = "no_presenter"
}

public struct RemoteScreenPresented: Sendable, Hashable {
    public let screen: String
    public let render: RemoteScreenRender
    public let miss: RemoteScreenHeldMiss
    public let fallbackReason: RemoteScreenFallbackReason?
    public let readyAtMs: Int?
    public let presentAtMs: Int?
    public let presentedAtMs: Int?

    public init(screen: String, render: RemoteScreenRender, miss: RemoteScreenHeldMiss, fallbackReason: RemoteScreenFallbackReason? = nil,
                readyAtMs: Int? = nil, presentAtMs: Int? = nil, presentedAtMs: Int? = nil) {
        self.screen = screen
        self.render = render
        self.miss = miss
        self.fallbackReason = render == .fallback ? fallbackReason : nil
        self.readyAtMs = readyAtMs
        self.presentAtMs = presentAtMs
        self.presentedAtMs = presentedAtMs
    }
}

public struct RemoteScreenHeld<Item> {
    public static var limit: Int { 3 }

    private struct Entry {
        let key: RemoteScreenHeldKey
        let item: Item
        let order: Int
    }

    public struct Lent {
        public let item: Item?
        public let miss: RemoteScreenHeldMiss
    }

    private var entries: [Entry] = []
    private var visible: [RemoteScreenHeldKey] = []
    private var shown: [RemoteScreenHeldKey: Int] = [:]
    private var lent: Set<RemoteScreenHeldKey> = []
    private var gone: [String: RemoteScreenHeldMiss] = [:]
    private var counter = 0

    public init() {}

    public var count: Int { entries.count }
    public var keys: [RemoteScreenHeldKey] { entries.map(\.key) }

    public func item(_ key: RemoteScreenHeldKey) -> Item? {
        entries.first { $0.key == key }?.item
    }

    public func isLent(_ key: RemoteScreenHeldKey) -> Bool { lent.contains(key) }

    public func timesShown(_ key: RemoteScreenHeldKey) -> Int { shown[key] ?? 0 }

    public mutating func seen(_ key: RemoteScreenHeldKey) {
        visible.removeAll { $0 == key }
        visible.insert(key, at: 0)
        if visible.count > Self.limit { visible.removeLast(visible.count - Self.limit) }
    }

    public mutating func keep(_ item: Item, for key: RemoteScreenHeldKey) -> [Item] {
        var dropped = entries.filter { $0.key == key }.map(\.item)
        entries.removeAll { $0.key == key }
        counter += 1
        entries.append(Entry(key: key, item: item, order: counter))
        gone[key.sha256] = nil
        dropped += trim()
        return dropped
    }

    public mutating func lend(_ key: RemoteScreenHeldKey) -> Lent {
        shown[key, default: 0] += 1
        if let entry = entries.first(where: { $0.key == key }) {
            lent.insert(key)
            return Lent(item: entry.item, miss: .none)
        }
        if entries.contains(where: { $0.key.sha256 == key.sha256 }) { return Lent(item: nil, miss: .keyMismatch) }
        return Lent(item: nil, miss: gone[key.sha256] ?? .notPrepared)
    }

    public mutating func lendNew(_ item: Item, for key: RemoteScreenHeldKey) -> [Item] {
        lent.insert(key)
        return keep(item, for: key)
    }

    public mutating func giveBack(_ key: RemoteScreenHeldKey) -> [Item] {
        lent.remove(key)
        return trim()
    }

    public mutating func remove(_ key: RemoteScreenHeldKey, as miss: RemoteScreenHeldMiss? = nil) -> Item? {
        guard let index = entries.firstIndex(where: { $0.key == key }) else {
            if let miss { gone[key.sha256] = miss }
            return nil
        }
        lent.remove(key)
        if let miss { gone[key.sha256] = miss }
        return entries.remove(at: index).item
    }

    public mutating func dropAll() -> [Item] {
        let lent = lent
        return drop(as: .evicted) { !lent.contains($0.key) }
    }

    public mutating func dropAll(where isGone: (Item) -> Bool) -> [Item] {
        let lent = lent
        return drop(as: .keyMismatch) { isGone($0.item) && !lent.contains($0.key) }
    }

    public mutating func keepOnly(sha256s: Set<String>) -> [Item] {
        let lent = lent
        return drop(as: .staleSet) { !sha256s.contains($0.key.sha256) && !lent.contains($0.key) }
    }

    private mutating func drop(as miss: RemoteScreenHeldMiss, where isGone: (Entry) -> Bool) -> [Item] {
        let dropped = entries.filter(isGone)
        entries.removeAll(where: isGone)
        for entry in dropped { gone[entry.key.sha256] = miss }
        return dropped.map(\.item)
    }

    private func rank(_ entry: Entry) -> (Int, Int, Int) {
        (visible.firstIndex(of: entry.key) ?? Int.max, -(shown[entry.key] ?? 0), -entry.order)
    }

    private mutating func trim() -> [Item] {
        var dropped: [Item] = []
        while entries.count > Self.limit {
            let candidates = entries.indices.filter { !lent.contains(entries[$0].key) }
            guard let worst = candidates.max(by: { rank(entries[$0]) < rank(entries[$1]) }) else { break }
            let entry = entries.remove(at: worst)
            gone[entry.key.sha256] = .evicted
            dropped.append(entry.item)
        }
        return dropped
    }
}

public enum RemoteScreenHold {
    public static let styleID = "ags-hold"

    public static let pauseScript = """
    (function () {
      if (document.getElementById('\(styleID)')) { return; }
      var style = document.createElement('style');
      style.id = '\(styleID)';
      style.textContent = '*,*::before,*::after{animation-play-state:paused!important}';
      var put = function () {
        var root = document.documentElement;
        if (!root) { return false; }
        root.appendChild(style);
        return true;
      };
      if (!put()) {
        new MutationObserver(function (records, observer) { if (put()) { observer.disconnect(); } })
          .observe(document, { childList: true });
      }
    })();
    """

    public static let resumeScript = "(function () { var style = document.getElementById('\(styleID)'); if (style) { style.remove(); } })();"

    public static func contextScript(_ context: JSONValue) -> String {
        "Object.defineProperty(window, 'agsScreenContext', { value: Object.freeze(\(context.text)), writable: false, configurable: false });"
    }
}
