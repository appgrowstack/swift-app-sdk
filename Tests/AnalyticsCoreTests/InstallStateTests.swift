import Foundation
import Testing
@testable import AnalyticsCore
import AnalyticsTesting

private func makeDefaults() -> UserDefaults {
    UserDefaults(suiteName: "swift-analytics.tests.\(UUID().uuidString)")!
}

@Suite("インストールの ID")
struct InstallIDTests {

    @Test("初めて読んだときに UUID を作って保存し、次からは同じものを返す")
    func makesOnceAndKeeps() throws {
        let defaults = makeDefaults()
        let first = InstallID.current(defaults: defaults)
        #expect(UUID(uuidString: first) != nil)
        #expect(first == first.lowercased())
        #expect(InstallID.current(defaults: defaults) == first)
    }

    @Test("reset すると新しい ID になる。UUID でない値は作り直す")
    func resetsAndRepairs() {
        let defaults = makeDefaults()
        let first = InstallID.current(defaults: defaults)
        InstallID.reset(defaults: defaults)
        #expect(InstallID.current(defaults: defaults) != first)

        defaults.set("not-a-uuid", forKey: InstallID.key)
        #expect(UUID(uuidString: InstallID.current(defaults: defaults)) != nil)
    }
}

@Suite("前のバージョンの install ID を引き継ぐ")
struct InstallIDAdoptTests {

    @Test("まだ無ければ渡した ID を大小を変えずに保存し、current がそれを返す")
    func adoptsWhenEmpty() {
        let defaults = makeDefaults()
        let legacy = "8C1F2A4E-0B7D-4E8A-9C3B-1D2E3F405162"
        #expect(InstallID.adopt(legacy, defaults: defaults))
        #expect(InstallID.current(defaults: defaults) == legacy)
    }

    @Test("小文字の ID も大小が混在した ID もそのまま保つ")
    func keepsCaseAsPassed() {
        for legacy in ["8c1f2a4e-0b7d-4e8a-9c3b-1d2e3f405162", "8c1F2a4E-0B7d-4e8A-9c3B-1d2E3f405162"] {
            let defaults = makeDefaults()
            #expect(InstallID.adopt(legacy, defaults: defaults))
            #expect(InstallID.current(defaults: defaults) == legacy)
        }
    }

    @Test("引き継がなければ、作る ID は今まで通り小文字")
    func madeIDStaysLowercase() {
        let defaults = makeDefaults()
        let made = InstallID.current(defaults: defaults)
        #expect(made == made.lowercased())
    }

    @Test("もうあれば替えない。UUID でない値は受けない")
    func keepsExistingAndRejectsNonUUID() {
        let defaults = makeDefaults()
        #expect(!InstallID.adopt("legacy-id", defaults: defaults))
        let made = InstallID.current(defaults: defaults)
        #expect(!InstallID.adopt(UUID().uuidString, defaults: defaults))
        #expect(InstallID.current(defaults: defaults) == made)
    }
}

@Suite("インストールでの回数")
struct OccurrenceCountTests {

    @Test("next は 1 から数え、キーごとに分かれ、current は足さない")
    func countsPerKey() {
        let defaults = makeDefaults()
        #expect(OccurrenceCount.current("paywall_shown", defaults: defaults) == 0)
        #expect(OccurrenceCount.next("paywall_shown", defaults: defaults) == 1)
        #expect(OccurrenceCount.next("paywall_shown", defaults: defaults) == 2)
        #expect(OccurrenceCount.next("whats_new_shown", defaults: defaults) == 1)
        #expect(OccurrenceCount.current("paywall_shown", defaults: defaults) == 2)
    }

    @Test("reset は 1 つ、resetAll は全部を忘れる。ほかのキーは変更しない")
    func resets() {
        let defaults = makeDefaults()
        defaults.set("keep", forKey: "app.other")
        OccurrenceCount.next("a", defaults: defaults)
        OccurrenceCount.next("b", defaults: defaults)
        OccurrenceCount.reset("a", defaults: defaults)
        #expect(OccurrenceCount.current("a", defaults: defaults) == 0)
        #expect(OccurrenceCount.current("b", defaults: defaults) == 1)
        OccurrenceCount.resetAll(defaults: defaults)
        #expect(OccurrenceCount.current("b", defaults: defaults) == 0)
        #expect(defaults.string(forKey: "app.other") == "keep")
    }

    @Test("同時に数えても取りこぼさない")
    func concurrent() async {
        let defaults = makeDefaults()
        nonisolated(unsafe) let shared = defaults
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<100 {
                group.addTask { OccurrenceCount.next("x", defaults: shared) }
            }
        }
        #expect(OccurrenceCount.current("x", defaults: defaults) == 100)
    }

    @Test("adopt は前のバージョンの数を一度だけ足し、次の next はその続きから数える")
    func adoptsOnce() {
        let defaults = makeDefaults()
        #expect(OccurrenceCount.adopt("paywall_shown", count: 4, defaults: defaults) == 4)
        #expect(OccurrenceCount.adopt("paywall_shown", count: 4, defaults: defaults) == 4)
        #expect(OccurrenceCount.next("paywall_shown", defaults: defaults) == 5)
        #expect(OccurrenceCount.adopt("whats_new_shown", count: -2, defaults: defaults) == 0)
        #expect(OccurrenceCount.adopt("whats_new_shown", count: 3, defaults: defaults) == 0)
    }

    @Test("adopt の前に数えていた分には足す。resetAll の後に古い数は戻らない")
    func adoptAddsAndSurvivesReset() {
        let defaults = makeDefaults()
        OccurrenceCount.next("paywall_shown", defaults: defaults)
        #expect(OccurrenceCount.adopt("paywall_shown", count: 2, defaults: defaults) == 3)
        OccurrenceCount.resetAll(defaults: defaults)
        #expect(OccurrenceCount.adopt("paywall_shown", count: 2, defaults: defaults) == 0)
        #expect(OccurrenceCount.next("paywall_shown", defaults: defaults) == 1)
    }
}

@Suite("ビルドの種類")
struct BuildChannelTests {

    @Test("Debug・シミュレータ・開発用の署名は debug")
    func debugWins() {
        #expect(BuildChannel.resolve(isDebugBuild: true, isSimulator: false, hasEmbeddedProvisioningProfile: false, receiptName: "receipt") == .debug)
        #expect(BuildChannel.resolve(isDebugBuild: false, isSimulator: true, hasEmbeddedProvisioningProfile: false, receiptName: "sandboxReceipt") == .debug)
        #expect(BuildChannel.resolve(isDebugBuild: false, isSimulator: false, hasEmbeddedProvisioningProfile: true, receiptName: "sandboxReceipt") == .debug)
    }

    @Test("sandbox のレシートは TestFlight、それ以外は App Store")
    func receiptDecides() {
        #expect(BuildChannel.resolve(isDebugBuild: false, isSimulator: false, hasEmbeddedProvisioningProfile: false, receiptName: "sandboxReceipt") == .testflight)
        #expect(BuildChannel.resolve(isDebugBuild: false, isSimulator: false, hasEmbeddedProvisioningProfile: false, receiptName: "receipt") == .appstore)
        #expect(BuildChannel.resolve(isDebugBuild: false, isSimulator: false, hasEmbeddedProvisioningProfile: false, receiptName: nil) == .appstore)
    }

    @Test("値は封筒の channel の綴り")
    func rawValues() {
        #expect(BuildChannel.allCases.map(\.rawValue) == ["debug", "testflight", "appstore"])
    }
}

@Suite("初めての起動")
struct FirstLaunchTests {

    @Test("アプリが前に自分の規則で送っていれば（sentBefore）送らず、送ったフラグだけ残す")
    func respectsTheAppsOwnRecord() {
        let defaults = makeDefaults()
        let recorder = RecordingAnalytics()
        #expect(FirstLaunch.recordLaunch(sendingTo: recorder, sentBefore: true, defaults: defaults) == nil)
        #expect(FirstLaunch.recordLaunch(sendingTo: recorder, defaults: defaults) == nil)
        #expect(recorder.count(of: "first_open") == 0)
    }

    @Test("新しく入れた端末では first_open{kind: fresh} を1回だけ送る")
    func sendsFreshOnce() {
        let defaults = makeDefaults()
        let recorder = RecordingAnalytics()
        let start = Date(timeIntervalSince1970: 1_790_000_000)

        #expect(FirstLaunch.recordLaunch(sendingTo: recorder, defaults: defaults, now: start) == .fresh)
        #expect(FirstLaunch.recordLaunch(sendingTo: recorder, defaults: defaults, now: start) == nil)

        #expect(recorder.count(of: "first_open") == 1)
        #expect(recorder.events.first?.parameters == ["kind": .text("fresh")])
        #expect(FirstLaunch.daysSince(defaults: defaults, now: start.addingTimeInterval(86_400 * 3)) == 3)
    }

    @Test("前のバージョンが起動の時刻を残していれば upgraded")
    func upgradedFromEarlierStamp() {
        let defaults = makeDefaults()
        defaults.set(1_700_000_000.0, forKey: "analytics.firstLaunchAt")
        let recorder = RecordingAnalytics()

        #expect(FirstLaunch.recordLaunch(sendingTo: recorder, defaults: defaults) == .upgraded)
        #expect(defaults.double(forKey: "analytics.firstLaunchAt") == 1_700_000_000)
    }

    @Test("アプリが前のバージョンのデータを持っていると言えば upgraded")
    func upgradedFromPriorData() {
        let recorder = RecordingAnalytics()
        #expect(FirstLaunch.recordLaunch(sendingTo: recorder, hasPriorData: true, defaults: makeDefaults()) == .upgraded)
        #expect(recorder.events.first?.parameters == ["kind": .text("upgraded")])
    }

    @Test("reset の後はまた初めての起動として扱う")
    func resetStartsOver() {
        let defaults = makeDefaults()
        let recorder = RecordingAnalytics()
        FirstLaunch.recordLaunch(sendingTo: recorder, defaults: defaults)
        FirstLaunch.reset(defaults: defaults)
        #expect(FirstLaunch.recordLaunch(sendingTo: recorder, defaults: defaults) == .fresh)
    }

    @Test("kind を決める API: パッケージの判定を受けてアプリの値を1回だけ送る")
    func appDecidesKind() {
        let defaults = makeDefaults()
        let recorder = RecordingAnalytics()
        var suggestions: [FirstOpenKind] = []
        let sent = FirstLaunch.recordLaunch(sendingTo: recorder, hasPriorData: true, defaults: defaults) { suggested in
            suggestions.append(suggested)
            return "existing"
        }
        #expect(sent == "existing")
        #expect(suggestions == [.upgraded])
        #expect(FirstLaunch.recordLaunch(sendingTo: recorder, defaults: defaults) { $0.rawValue } == nil)
        #expect(recorder.count(of: "first_open") == 1)
        #expect(recorder.events.first?.parameters == ["kind": .text("existing")])
        #expect(recorder.events.first?.kind == .outcome)
        #expect(recorder.events.first?.dedup == .install)
    }

    @Test("kind を決める API でも sentBefore なら送らず、決める関数も呼ばない")
    func appDecidesKindRespectsSentBefore() {
        let recorder = RecordingAnalytics()
        var called = false
        let sent = FirstLaunch.recordLaunch(sendingTo: recorder, sentBefore: true, defaults: makeDefaults()) { _ in
            called = true
            return "existing"
        }
        #expect(sent == nil)
        #expect(!called)
        #expect(recorder.count(of: "first_open") == 0)
    }
}

@Suite("作り手の端末")
struct InternalDeviceTests {

    @Test("フラグを付けたときに internal_device を1回だけ送り、フラグを残す")
    func marksOnce() {
        let defaults = makeDefaults()
        let recorder = RecordingAnalytics()

        #expect(!AnalyticsInternalDevice.isInternal(defaults: defaults))
        #expect(AnalyticsInternalDevice.mark(sendingTo: recorder, defaults: defaults))
        #expect(!AnalyticsInternalDevice.mark(sendingTo: recorder, defaults: defaults))

        #expect(AnalyticsInternalDevice.isInternal(defaults: defaults))
        #expect(recorder.count(of: "internal_device") == 1)
    }

    @Test("sendAgain ならフラグがあっても再送する（uid が替わったとき）")
    func sendsAgainWhenAsked() {
        let defaults = makeDefaults()
        let recorder = RecordingAnalytics()
        AnalyticsInternalDevice.mark(sendingTo: recorder, defaults: defaults)
        #expect(AnalyticsInternalDevice.mark(sendingTo: recorder, defaults: defaults, sendAgain: true))
        #expect(recorder.count(of: "internal_device") == 2)
    }

    @Test("パッケージが送る出来事は install で数える outcome")
    func commonEventShape() {
        #expect(CommonEvent.internalDevice.dedup == .install)
        #expect(CommonEvent.firstOpen(kind: .fresh).kind == .outcome)
        #expect(FirstOpenKind.allCases.map(\.rawValue) == ["fresh", "upgraded"])
    }
}
