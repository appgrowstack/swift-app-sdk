# 操作

タップは必ず結果を1つ返す。済んだ・理由付きで今はできない・理由付きで失敗した、のどれか。SDKは結果を `action_result` で送るので、何も起きないボタンを、あきらめた人からでなく数字から見つけられる。

[English](actions.md)

## プロダクト

| プロダクト | 中身 | 頼る物 |
|---|---|---|
| `ActionCore` | `AppAction`・`ActionID`・`ActionReason`・`ActionReadiness`・`ActionResult`・`ActionFailure`・`ActionRecord`・`ActionReporter` | Foundation・Observation |
| `ActionSwiftUI` | `ActionButton`・`ActionButtonState`・`actionReasonStyle(font:color:)` | `ActionCore` |
| `ActionTesting` | `ActionRecorder` | `ActionCore` |
| `SetupAppGrowStack` | `ActionReporter.analytics(_:)`・`ActionResultEvent` | `ActionCore`・`AnalyticsCore` |

## 形

- `readiness` は「今できるか」を `.ready` か `.blocked(理由)` で返す。ボタンに何を出すかと、タップで動くかを同じ関数で決めるので、2つがずれない
- `readiness` のクロージャは `@Observable` のクラスから値を読む。画面の `@State` を直接読むと、クロージャを作った時の値のままになり、入力が変わってもボタンが変わらない
- `readiness` が止めた時の理由は、`.ready` になったら `ActionButton` から消える。操作が返した理由は、次のタップか `clearResult()` まで残る
- `run()` は `ActionResult` を1つ返す。`.done`・`.blocked(理由)`（何も実行しなかった）・`.failed(理由)`（実行したが失敗した）のどれか。投げた `ActionFailure` はその理由に、`URLError` は `offline`・`timeout`・`server` に、ほかは `unknown` になる
- `run()` は必ず `ActionRecord`（`action`・`result`・`reason`・`ms`）を1件送る。実行中にもう一度押すと、実行せず `.blocked(.busy)` を返す
- 操作ごとに時間の上限を持つ（既定は30秒）。過ぎたら処理を止めて `.failed(.timeout)` にする
- 理由は決まった値（`offline`・`limit`・`not_allowed`・`no_data`・`server`・`timeout`・`busy`・`not_signed_in`・`unavailable`・`cancelled`・`unknown`）と、アプリがカタログに書いた値

## カタログに操作を書く

操作は全部、アプリの計測のカタログの `actions` に書く。サーバーは、ここに書いた操作を登録なしで全部監視する。`done` の割合、公開から一度も `done` が無い操作、`blocked` と `failed` の理由の内訳を見る。

```yaml
actions:
  - id: ai_weekly
    description: Write this week's AI review
    reasons: [no_data, offline, limit, server, timeout, not_enough_practice]
  - id: open_pass
    description: Open the pass paywall from a button
    reasons: [unavailable]
```

`id` と理由は英小文字と `_` の40字まで。`description` は利用者が何をしたいのかを書く。カタログは `dialect: envelope` にする。ジェネレーターは、Swift（`--out`）にidとアプリの理由を書き、JSON（`--json`）とTypeScript（`--ts`）のカタログに `actions` を書く。

```swift
public extension ActionID {
    static let aiWeekly: ActionID = "ai_weekly"
    static let openPass: ActionID = "open_pass"
    static let catalog: [ActionID] = [.aiWeekly, .openPass]
}

public extension ActionReason {
    static let notEnoughPractice: ActionReason = "not_enough_practice"
}
```

## 操作を作る

```swift
import ActionCore

let reporter = ActionReporter.analytics(analytics)

let weekly = AppAction(.aiWeekly, reporter: reporter, readiness: {
    guard store.practicedThisWeek else { return .blocked(.noData) }
    guard network.isOnline else { return .blocked(.offline) }
    return .ready
}) {
    let review = try await api.weeklyReview()
    store.weekly = review
    return review.isFallback ? .failed(.server) : .done
}

let result = await weekly.run()
```

## ボタン

`ActionButton` は操作を実行し、実行中は重ねて押せず、`blocked` と `failed` の時はボタンの下に理由を出す。ラベルとボタンの見た目はアプリが決める。理由の行は外せず、変えられるのは字の大きさと色だけ。UIのテスト用に、ボタンは `action.<id>`、理由は `action.<id>.reason`。

```swift
import ActionSwiftUI

ActionButton(weekly, message: { reason in reasonText(reason) }) { state in
    HStack {
        if state.isRunning { ProgressView() }
        Text("Write my review")
    }
}
.buttonStyle(.borderedProminent)
.actionReasonStyle(font: .callout, color: .orange)
```

## ボタンの後ろのペイウォール

タップで開くペイウォールは `paywall.open(_:)` を使う。何も出さずに終わることが無い（[ペイウォール](paywall.ja.md)）。`recommend(_:)` はアプリから勧めるペイウォールだけに使う。

```swift
let openPass = AppAction(.openPass, reporter: reporter) {
    switch await paywall.open("practice_limit") {
    case .unavailable: .failed(.unavailable)
    case .entitled, .purchased, .restored, .closed: .done
    }
}
```

## アプリに取り込む手順

1. SDKを0.29.0に上げ、`ActionCore` と `ActionSwiftUI`（テストには `ActionTesting`）を足す
2. 処理をするボタンを全部カタログの `actions` に書き、出しうる理由も書き、カタログを作り直す
3. 起動の時に `ActionReporter` を1つ作る（`ActionReporter.analytics(analytics)`、またはアプリの送り先に `ActionRecord.eventName` と `record.parameters` を送る関数）
4. 書いたボタンごとに、ボタンを隠す・押せなくする条件と、処理の中の `guard … else { return }` を1つの `readiness` にまとめ、処理が `ActionResult` を返すようにする
5. ボタンを `ActionButton` に替え、理由ごとのアプリの文を渡す
6. `Paywall` の `present(_:)` を、ボタンの後ろは `open(_:)`、ほかは `recommend(_:)` に替える
7. テストで、操作ごとに `done` と各 `blocked` の理由を1回ずつ通し、`ActionRecorder` で確認する

## 例：AIの週のふりかえり

週のふりかえりのカードは、その週に練習が無いと `guard … else { return }` で終わり、ボタンが動かないように見えていた。操作にすると、どの道でも結果を返し、画面に理由を出す。

```swift
@Observable @MainActor
public final class AiStore {
    public private(set) var weekly: AiAnswer?
    public private(set) lazy var weeklyAction = AppAction(.aiWeekly, reporter: ctx.actions,
                                                          readiness: { [unowned self] in weeklyReadiness },
                                                          perform: { [unowned self] in try await writeWeekly() })

    var weeklyReadiness: ActionReadiness {
        guard weeklyAvailable else { return .blocked(.notAllowed) }
        guard consent == .granted else { return .blocked(.notAllowed) }
        guard ctx.network.isOnline else { return .blocked(.offline) }
        return .ready
    }

    func writeWeekly() async throws -> ActionResult {
        let week = try ctx.db.weeklyInput(today: ctx.today)
        guard !week.sections.isEmpty else { return .blocked(.noData) }
        do {
            let answer = try await ctx.api.aiAsk(AiAskRequest(kind: "weekly", lang: lang, week: week))
            weekly = AiAnswer(kind: "weekly", question: nil, text: answer.text, fallback: answer.result != "ok")
            return answer.result == "ok" ? .done : .failed(.server)
        } catch let error as APIError where error.reason == "ai_limit" {
            return .failed(.limit)
        }
    }
}

struct WeeklyReviewCard: View {
    let ai: AiStore

    var body: some View {
        ActionButton(ai.weeklyAction, message: AiProblemText.text) { state in
            HStack {
                if state.isRunning { ProgressView() }
                Text("Write my review")
            }
        }
        .buttonStyle(.borderedProminent)
    }
}
```

## テスト

```swift
import ActionTesting

let recorder = ActionRecorder()
let action = AppAction(.aiWeekly, reporter: recorder.reporter) { .done }
await action.run()
#expect(recorder.outcomes(.aiWeekly) == [.done])
```
