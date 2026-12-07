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

public struct RemoteScreenPrepared<Item> {
    public static var limit: Int { 2 }
    public static var maxAgeMs: Int { 180_000 }

    private struct Entry {
        let key: RemoteScreenPreparedKey
        let item: Item
        let atMs: Int
    }

    private var entries: [Entry] = []

    public init() {}

    public var count: Int { entries.count }

    public func has(_ key: RemoteScreenPreparedKey, atMs: Int) -> Bool {
        entries.contains { $0.key == key && Self.isFresh($0, atMs: atMs) }
    }

    public mutating func keep(_ item: Item, for key: RemoteScreenPreparedKey, atMs: Int) -> [Item] {
        var dropped = drop { $0.key.placement == key.placement || !Self.isFresh($0, atMs: atMs) }
        entries.append(Entry(key: key, item: item, atMs: atMs))
        while entries.count > Self.limit { dropped.append(entries.removeFirst().item) }
        return dropped
    }

    public mutating func take(_ key: RemoteScreenPreparedKey, atMs: Int) -> (item: Item?, dropped: [Item]) {
        guard let index = entries.firstIndex(where: { $0.key.placement == key.placement }) else { return (nil, []) }
        let entry = entries.remove(at: index)
        return entry.key == key && Self.isFresh(entry, atMs: atMs) ? (entry.item, []) : (nil, [entry.item])
    }

    public mutating func dropAll() -> [Item] {
        drop { _ in true }
    }

    public mutating func drop(otherThan setVersion: Int) -> [Item] {
        drop { $0.key.setVersion != setVersion }
    }

    private mutating func drop(where gone: (Entry) -> Bool) -> [Item] {
        let dropped = entries.filter(gone).map(\.item)
        entries.removeAll(where: gone)
        return dropped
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
