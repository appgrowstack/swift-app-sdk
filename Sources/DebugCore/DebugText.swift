import Foundation

public struct DebugText: Sendable, Hashable {
    public let japanese: Bool

    public init(japanese: Bool) {
        self.japanese = japanese
    }

    public static var current: DebugText {
        DebugText(japanese: Locale.preferredLanguages.first?.hasPrefix("ja") ?? false)
    }

    func pick(_ en: String, _ ja: String) -> String { japanese ? ja : en }

    public var menuTitle: String { pick("Debug menu", "デバッグのメニュー") }
    public var close: String { pick("Close", "閉じる") }
    public var actual: String { pick("Actual", "実際のまま") }
    public var premium: String { pick("Premium", "Premium") }
    public var free: String { pick("Free", "無料") }
    public var expired: String { pick("Expired", "期限切れ") }
    public var product: String { pick("Product", "商品") }
    public var none: String { pick("None", "無し") }
    public var reload: String { pick("Read again", "今読み直す") }
    public var copied: String { pick("Copied", "コピーした") }
    public var confirm: String { pick("Erase", "消す") }
    public var cancel: String { pick("Cancel", "やめる") }
    public var open: String { pick("Open", "開く") }
    public var production: String { pick("Production", "本番") }
    public var staging: String { pick("Staging", "staging") }
    public var local: String { pick("Local", "手元") }
    public var restartNote: String { pick("Switch and close the app", "切り替えてアプリを閉じる") }

    public func group(_ group: DebugItemGroup) -> String {
        switch group {
        case .read: pick("Read", "読む")
        case .override: pick("Override", "上書き")
        case .development: pick("Development only", "開発だけ")
        }
    }
    public var unknownScenario: String { pick("Unknown scenario", "知らないシナリオ") }
    public var overriding: String { pick("Overriding", "上書き中") }
    public var simulatedPurchases: String { pick("Simulated purchases", "模擬の購入") }
    public var clock: String { pick("Clock", "時計") }
    public var experiments: String { pick("Experiments", "実験") }
    public var source: String { pick("Source", "取得先") }
    public var addHour: String { pick("+1 hour", "+1時間") }
    public var addDay: String { pick("+1 day", "+1日") }
    public var addWeek: String { pick("+7 days", "+7日") }
    public var addMonth: String { pick("+30 days", "+30日") }
    public var setDate: String { pick("Set date", "日時にする") }
    public var resetClock: String { pick("Back to now", "戻す") }
    public var linkPlaceholder: String { pick("https://…/app/preview/…", "https://…/app/preview/…") }
    public var purchaseQuestion: String { pick("Simulated purchase", "模擬の購入") }
    public var restoreQuestion: String { pick("Simulated restore", "模擬の復元") }

    public func purchase(_ choice: DebugPurchaseChoice) -> String {
        switch choice {
        case .success: pick("Success", "成功")
        case .cancelled: pick("Cancelled", "取り消し")
        case .pending: pick("Pending", "保留")
        case .failed: pick("Failed", "失敗")
        }
    }

    public func restore(_ choice: DebugRestoreChoice) -> String {
        switch choice {
        case .found: pick("Something to restore", "戻す物あり")
        case .nothing: pick("Nothing to restore", "戻す物無し")
        case .failed: pick("Failed", "失敗")
        }
    }

    public func entitlement(_ kind: DebugEntitlementOverride.Kind?) -> String {
        switch kind {
        case nil: actual
        case .premium?: premium
        case .free?: free
        case .expired?: expired
        }
    }

    public func offset(_ seconds: Int) -> String {
        let sign = seconds < 0 ? "-" : "+"
        let value = abs(seconds)
        if value % 86_400 == 0 { return sign + pick("\(value / 86_400)d", "\(value / 86_400)日") }
        if value % 3600 == 0 { return sign + pick("\(value / 3600)h", "\(value / 3600)時間") }
        return sign + pick("\(value)s", "\(value)秒")
    }

    public func title(_ item: DebugItem, resets: [String: String], scenarios: [String: String]) -> String {
        switch item.kind {
        case .reset(let id): return resets[id] ?? sdkReset(id)
        case .scenario(let id): return scenarios[id] ?? id
        default: return title(item.id)
        }
    }

    public func title(_ id: String) -> String {
        switch id {
        case DebugItemID.boardState: pick("State", "状態")
        case DebugItemID.boardEntitlement: pick("Entitlement", "権利")
        case DebugItemID.boardSet: pick("Loaded set", "読んだ組")
        case DebugItemID.boardCampaigns: pick("Campaigns", "件の一覧")
        case DebugItemID.boardTraces: pick("Decision traces", "判定の跡")
        case DebugItemID.boardExplain: pick("Try with current values", "今の値で試す")
        case DebugItemID.boardEvents: pick("Recent events", "最近の計測")
        case DebugItemID.boardSessions: pick("Session", "セッション")
        case DebugItemID.boardOffers: pick("Offer windows", "オファーの期間")
        case DebugItemID.export: pick("Export (copy JSON)", "書き出す（JSON をコピー）")
        case DebugItemID.internalDevice: pick("Exclude this device from counts", "この端末を集計から外す")
        case DebugItemID.entitlementOverride: pick("Entitlement override", "権利の上書き")
        case DebugItemID.purchaseSimulate: pick("Simulate purchases", "模擬の購入")
        case DebugItemID.presentPlacement: pick("Show placement", "プレースメントを出す")
        case DebugItemID.presentCampaign: pick("Show campaign", "件を出す")
        case DebugItemID.presentScreen: pick("Show screen", "画面を出す")
        case DebugItemID.presentLink: pick("Open link", "リンクで出す")
        case DebugItemID.resetEverything: pick("Start as a new person", "新しい人として始める")
        case DebugItemID.clockOffset: pick("Move the clock", "時計を進める")
        case DebugItemID.experimentPin: pick("Pin experiment variants", "実験の案の固定")
        case DebugItemID.offersClear: pick("Clear offer records", "オファーの記録を消す")
        case DebugItemID.source: pick("Source", "取得先")
        default: id
        }
    }

    public func sdkReset(_ id: String) -> String {
        switch id {
        case DebugReset.onboarding: pick("Redo onboarding", "オンボーディングをやり直す")
        case DebugResets.campaignCounts: pick("Campaign counts", "件の回数の記録")
        case DebugResets.campaignSides: pick("Holdout sides", "holdout の側")
        case DebugResets.campaignSet: pick("Local set", "手元の組")
        case DebugResets.entitlementCache: pick("Entitlement cache", "権利のキャッシュ")
        case DebugResets.offers: pick("Offer windows", "オファーの期間")
        case DebugResets.firstLaunch: pick("First launch", "初回の起動")
        case DebugResets.overrides: pick("All overrides", "上書きの全部")
        default: id
        }
    }

    public func resetPrompt(_ title: String) -> String {
        pick("Erase \(title)?", "\(title)を消す？")
    }
}
