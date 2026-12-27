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

    public var menuTitle: String { pick("Debug", "デバッグ") }
    public var close: String { pick("Close", "閉じる") }
    public var actual: String { pick("Don't change", "変えない") }
    public var premium: String { "Premium" }
    public var free: String { pick("Free", "無料") }
    public var expired: String { pick("Expired", "期限切れ") }
    public var product: String { pick("Plan", "プラン") }
    public var none: String { pick("Not set", "決めない") }
    public var reload: String { pick("Reload", "読み直す") }
    public var copied: String { pick("Copied", "コピーしました") }
    public var copy: String { pick("Copy", "コピー") }
    public var sendNow: String { pick("Send now", "今すぐ送る") }
    public var confirm: String { pick("Erase", "消す") }
    public var cancel: String { pick("Cancel", "やめる") }
    public var cannotUndo: String { pick("This can't be undone.", "元に戻せません。") }
    public var open: String { pick("Open", "開く") }
    public var run: String { pick("Run", "実行") }
    public var production: String { pick("Production", "本番") }
    public var staging: String { pick("Staging", "ステージング") }
    public var local: String { pick("Local", "手元") }
    public var restartNote: String { pick("Switch and close the app", "切り替えてアプリを閉じる") }
    public var unknownScenario: String { pick("Unknown scenario", "見つからないシナリオ") }
    public var noChanges: String { pick("No changes", "変更なし") }
    public var changed: String { pick("Changed for testing", "テスト用に変更中") }
    public var simulatedPurchases: String { pick("Purchases skip the store", "ストアを通さない購入") }
    public var date: String { pick("Date", "日付") }
    public var today: String { pick("Today", "今日") }
    public var experiments: String { pick("Experiments", "実験") }
    public var source: String { pick("Server", "サーバー") }
    public var addHour: String { pick("+1 hour", "+1時間") }
    public var addDay: String { pick("+1 day", "+1日") }
    public var addWeek: String { pick("+7 days", "+7日") }
    public var addMonth: String { pick("+30 days", "+30日") }
    public var setDate: String { pick("Go to this date", "この日時にする") }
    public var resetClock: String { pick("Back to today", "今日に戻す") }
    public var linkPlaceholder: String { pick("https://…/app/preview/…", "https://…/app/preview/…") }
    public var purchaseQuestion: String { pick("Test purchase", "購入のテスト") }
    public var restoreQuestion: String { pick("Test restore", "復元のテスト") }

    public func source(_ source: DebugSource?) -> String {
        switch source {
        case nil: production
        case .staging?: staging
        case .local?: local
        }
    }

    public func section(_ section: DebugSection) -> String {
        switch section {
        case .main: pick("Common", "よく使う")
        case .show: pick("Show a screen now (ignores conditions)", "条件を無視して画面を出す")
        case .erase: pick("Erase", "消す")
        case .device: pick("This device", "この端末")
        case .inspect: pick("Inspect", "中身を見る")
        case .development: pick("Development", "開発用")
        }
    }

    public func purchase(_ choice: DebugPurchaseChoice) -> String {
        switch choice {
        case .success: pick("Success", "成功")
        case .cancelled: pick("Cancelled", "キャンセル")
        case .pending: pick("Pending", "保留")
        case .failed: pick("Failed", "失敗")
        }
    }

    public func restore(_ choice: DebugRestoreChoice) -> String {
        switch choice {
        case .found: pick("Restored", "復元できる")
        case .nothing: pick("Nothing to restore", "復元する物がない")
        case .failed: pick("Failed", "失敗")
        }
    }

    public func refund(_ result: DebugRefundResult) -> String {
        switch result {
        case .requested: pick("Refund requested", "返金を頼みました")
        case .cancelled: pick("Cancelled", "やめました")
        case .alreadyRequested: pick("Already requested for this purchase", "この購入の返金はもう頼んであります")
        case .failed: pick("Failed", "失敗しました")
        case .nothing: pick("No sandbox purchase to refund", "サンドボックスで買った、返金できる購入がありません")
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
        if seconds == 0 { return today }
        let sign = seconds < 0 ? "-" : "+"
        let value = abs(seconds)
        if value % 86_400 == 0 { return sign + pick("\(value / 86_400)d", "\(value / 86_400)日") }
        if value % 3600 == 0 { return sign + pick("\(value / 3600)h", "\(value / 3600)時間") }
        return sign + pick("\(value)s", "\(value)秒")
    }

    public func summary(_ overrides: DebugOverrides) -> String {
        var parts: [String] = []
        if let entitlement = overrides.entitlement {
            let name = self.entitlement(entitlement.kind)
            parts.append(entitlement.productID.map { pick("\(name) (\($0))", "\(name)（\($0)）") } ?? name)
        }
        if overrides.purchaseSimulation { parts.append(simulatedPurchases) }
        if overrides.clockOffset != 0 { parts.append("\(date) \(offset(overrides.clockOffset))") }
        if !overrides.experiments.isEmpty { parts.append(pick("\(experiments) \(overrides.experiments.count)", "\(experiments) \(overrides.experiments.count)件")) }
        if let source = overrides.source { parts.append("\(self.source) \(self.source(source))") }
        guard !parts.isEmpty else { return noChanges }
        return "\(changed): " + parts.joined(separator: pick(" · ", "・"))
    }

    public func title(_ item: DebugItem, resets: [String: String], scenarios: [String: String]) -> String {
        switch item.kind {
        case .reset(let id): return resets[id].map { id == DebugReset.onboarding ? sdkReset(id) : erase($0) } ?? sdkReset(id)
        case .scenario(let id): return scenarios[id] ?? id
        default: return title(item.id)
        }
    }

    public func erase(_ title: String) -> String {
        pick("Erase \(title)", "\(title)を消す")
    }

    public func title(_ id: String) -> String {
        switch id {
        case DebugItemID.entitlementOverride: pick("Subscription status", "課金の状態")
        case DebugItemID.clockOffset: pick("Move the app's date", "アプリの日付を進める")
        case DebugItemID.purchaseSimulate: pick("Test purchases without paying", "お金を払わずに購入を試す")
        case DebugItemID.purchaseRefund: pick("Ask for a sandbox refund", "サンドボックスの返金を頼む")
        case DebugItemID.experimentPin: pick("Choose A/B test variants", "A/Bテストの案を選ぶ")
        case DebugItemID.presentPlacement: pick("Show by placement", "場面を選んで出す")
        case DebugItemID.presentScreen: pick("Show a screen", "画面を選んで出す")
        case DebugItemID.presentCampaign: pick("Show a campaign", "キャンペーンを選んで出す")
        case DebugItemID.presentLink: pick("Open from a link", "リンクを入れて開く")
        case DebugItemID.offersClear: pick("Reset all offers", "オファーを全部やり直す")
        case DebugItemID.resetEverything: pick("Erase everything and start over", "全部消して最初から")
        case DebugItemID.internalDevice: pick("Leave this device out of analytics", "この端末を集計から外す")
        case DebugItemID.export: pick("Copy the current state", "今の状態をまとめてコピー")
        case DebugItemID.boardEntitlement: pick("Subscription details", "課金の状態の詳細")
        case DebugItemID.boardTraces: pick("Why a screen showed or not", "画面を出した・出さなかった理由")
        case DebugItemID.boardExplain: pick("Which screen would show now", "今どの画面が出るか")
        case DebugItemID.boardEvents: pick("Sent events", "送ったイベント")
        case DebugItemID.boardCampaigns: pick("Campaigns", "キャンペーンの一覧")
        case DebugItemID.boardOffers: pick("Offer timers", "オファーの残り期間")
        case DebugItemID.boardSet: pick("Settings from the server", "サーバーから読んだ設定")
        case DebugItemID.boardSessions: pick("Session recording status", "操作の録画の状態")
        case DebugItemID.boardState: pick("App and device", "アプリと端末の情報")
        case DebugItemID.source: pick("Server", "接続先のサーバー")
        default: id
        }
    }

    public func sdkReset(_ id: String) -> String {
        switch id {
        case DebugReset.onboarding: pick("Redo onboarding", "オンボーディングをやり直す")
        case DebugResets.overrides: pick("Undo all test changes", "テスト用の変更を全部戻す")
        case DebugResets.campaignCounts: pick("Erase screen show counts", "画面を出した回数を消す")
        case DebugResets.firstLaunch: pick("Erase the first open date", "初めて開いた日を消す")
        case DebugResets.campaignSides: pick("Erase A/B test groups", "A/Bテストの振り分けを消す")
        case DebugResets.offers: pick("Erase offer timers", "オファーの残り期間を消す")
        case DebugResets.entitlementCache: pick("Erase the saved purchase check", "保存した購入の確認を消す")
        case DebugResets.campaignSet: pick("Erase settings from the server", "サーバーから読んだ設定を消す")
        default: id
        }
    }
}
