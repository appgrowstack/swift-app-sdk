import Foundation

public struct RemoteScreenPreparedKey: Sendable, Hashable {
    public let placement: String
    public let source: String?
    public let campaign: String?
    public let setVersion: Int
    public let sha256: String
    public let offering: String?
    public let priceTier: String?
    public let facts: [String: RemoteScreenFact]

    public init(_ request: RemoteScreenRequest) {
        placement = request.placement
        source = request.source
        campaign = request.campaign
        setVersion = request.setVersion
        sha256 = request.screen.sha256
        offering = request.offering
        priceTier = request.priceTier
        facts = request.facts
    }
}

public enum RemoteScreenRender: String, Sendable, Hashable, CaseIterable {
    case prepared
    case opened
    case fallback
}

public enum RemoteScreenPreparedMiss: String, Sendable, Hashable, CaseIterable {
    case none
    case keyMismatch = "key_mismatch"
    case expired
    case evicted
    case staleSet = "stale_set"
    case failed
    case notPrepared = "not_prepared"
}

public struct RemoteScreenPresented: Sendable, Hashable {
    public let screen: String
    public let render: RemoteScreenRender
    public let miss: RemoteScreenPreparedMiss
    public let readyAtMs: Int?
    public let presentAtMs: Int?
    public let presentedAtMs: Int?

    public init(screen: String, render: RemoteScreenRender, miss: RemoteScreenPreparedMiss, readyAtMs: Int? = nil, presentAtMs: Int? = nil,
                presentedAtMs: Int? = nil) {
        self.screen = screen
        self.render = render
        self.miss = miss
        self.readyAtMs = readyAtMs
        self.presentAtMs = presentAtMs
        self.presentedAtMs = presentedAtMs
    }
}

public struct RemoteScreenPrepared<Item> {
    public static var limit: Int { 2 }
    public static var maxAgeMs: Int { 180_000 }

    private struct Entry {
        let key: RemoteScreenPreparedKey
        let item: Item
        let atMs: Int
    }

    public struct Taken {
        public let item: Item?
        public let miss: RemoteScreenPreparedMiss
        public let dropped: [Item]
    }

    private var entries: [Entry] = []
    private var gone: [String: RemoteScreenPreparedMiss] = [:]

    public init() {}

    public var count: Int { entries.count }

    public func has(_ key: RemoteScreenPreparedKey, atMs: Int) -> Bool {
        entries.contains { $0.key == key && Self.isFresh($0, atMs: atMs) }
    }

    public mutating func keep(_ item: Item, for key: RemoteScreenPreparedKey, atMs: Int) -> [Item] {
        gone[key.placement] = nil
        var dropped = drop(as: nil) { $0.key.placement == key.placement }
        dropped += drop(as: .expired) { !Self.isFresh($0, atMs: atMs) }
        entries.append(Entry(key: key, item: item, atMs: atMs))
        while entries.count > Self.limit {
            let evicted = entries.removeFirst()
            gone[evicted.key.placement] = .evicted
            dropped.append(evicted.item)
        }
        return dropped
    }

    public mutating func failed(_ placement: String) {
        guard !entries.contains(where: { $0.key.placement == placement }) else { return }
        gone[placement] = .failed
    }

    public mutating func take(_ key: RemoteScreenPreparedKey, atMs: Int) -> Taken {
        guard let index = entries.firstIndex(where: { $0.key.placement == key.placement }) else {
            return Taken(item: nil, miss: gone.removeValue(forKey: key.placement) ?? .notPrepared, dropped: [])
        }
        let entry = entries.remove(at: index)
        gone[key.placement] = nil
        if entry.key != key { return Taken(item: nil, miss: .keyMismatch, dropped: [entry.item]) }
        if !Self.isFresh(entry, atMs: atMs) { return Taken(item: nil, miss: .expired, dropped: [entry.item]) }
        return Taken(item: entry.item, miss: .none, dropped: [])
    }

    public mutating func dropAll() -> [Item] {
        drop(as: .evicted) { _ in true }
    }

    public mutating func drop(otherThan setVersion: Int) -> [Item] {
        drop(as: .staleSet) { $0.key.setVersion != setVersion }
    }

    private mutating func drop(as miss: RemoteScreenPreparedMiss?, where isGone: (Entry) -> Bool) -> [Item] {
        let dropped = entries.filter(isGone)
        entries.removeAll(where: isGone)
        if let miss { for entry in dropped { gone[entry.key.placement] = miss } }
        return dropped.map(\.item)
    }

    private static func isFresh(_ entry: Entry, atMs: Int) -> Bool {
        atMs - entry.atMs < maxAgeMs
    }
}

public enum RemoteScreenHold {
    public static let styleID = "ags-hold"

    public static let pauseScript = """
    (function () {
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
}
