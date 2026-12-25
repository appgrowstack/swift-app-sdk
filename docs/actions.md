# Actions

Every tap gives exactly one result: done, blocked with a reason, or failed with a reason. The SDK reports each result as `action_result`, so a button that does nothing can be found from the numbers instead of from a person who gave up.

[Japanese](actions.ja.md)

## Products

| Product | Contents | Depends on |
|---|---|---|
| `ActionCore` | `AppAction`, `ActionID`, `ActionReason`, `ActionReadiness`, `ActionResult`, `ActionFailure`, `ActionRecord`, `ActionReporter` | Foundation, Observation |
| `ActionSwiftUI` | `ActionButton`, `ActionButtonState`, `actionReasonStyle(font:color:)` | `ActionCore` |
| `ActionTesting` | `ActionRecorder` | `ActionCore` |
| `SetupAppGrowStack` | `ActionReporter.analytics(_:)`, `ActionResultEvent` | `ActionCore`, `AnalyticsCore` |

## The shape

- `readiness` answers "can this run now": `.ready` or `.blocked(reason)`. The same closure decides what the button shows and whether the tap runs, so the two cannot drift apart
- Read values in the `readiness` closure from an `@Observable` class. A closure that reads a view's `@State` keeps the value from when the closure was made, so the button does not change with the input
- The reason of a tap that `readiness` stopped goes away from `ActionButton` once `readiness` is `.ready`. A reason that the work returned stays until the next tap or `clearResult()`
- `run()` returns one `ActionResult`: `.done`, `.blocked(reason)` (nothing ran) or `.failed(reason)` (it ran and did not work). A thrown `ActionFailure` becomes its reason, a `URLError` becomes `offline`, `timeout` or `server`, anything else `unknown`
- `run()` always reports one `ActionRecord` (`action`, `result`, `reason`, `ms`). A second tap while it runs returns `.blocked(.busy)` without running again
- Each action has a time limit (30 seconds by default). Past it, the work is cancelled and the result is `.failed(.timeout)`
- Reasons are a fixed set (`offline`, `limit`, `not_allowed`, `no_data`, `server`, `timeout`, `busy`, `not_signed_in`, `unavailable`, `cancelled`, `unknown`) plus the reasons the app declares in its catalog

## Declaring actions in the catalog

Every action is written in the app's analytics catalog under `actions`. The server watches every action listed there without further setup: the share of `done`, an action that has never been `done` since a release, and the reasons of `blocked` and `failed`.

```yaml
actions:
  - id: ai_weekly
    description: Write this week's AI review
    reasons: [no_data, offline, limit, server, timeout, not_enough_practice]
  - id: open_pass
    description: Open the pass paywall from a button
    reasons: [unavailable]
```

`id` and each reason are lower snake case, up to 40 characters. `description` says what the person is trying to do. The catalog must use `dialect: envelope`. The generator writes the IDs and the app's own reasons for Swift (`--out`), and `actions` into the JSON (`--json`) and TypeScript (`--ts`) catalogs:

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

## Building an action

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

## The button

`ActionButton` runs the action, cannot be tapped twice while it runs, and shows the reason under the button when it is blocked or failed. The label and the button style are the app's. The reason line cannot be left out; only its font and color can change. The button is `action.<id>` and the reason `action.<id>.reason` for UI tests.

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

## Paywalls behind a button

A paywall opened by a tap uses `paywall.open(_:)`, which never ends silently (see [Paywall](paywall.md)). `recommend(_:)` is only for paywalls the app offers on its own.

```swift
let openPass = AppAction(.openPass, reporter: reporter) {
    switch await paywall.open("practice_limit") {
    case .unavailable: .failed(.unavailable)
    case .entitled, .purchased, .restored, .closed: .done
    }
}
```

## Adopting in an app

1. Raise the SDK to 0.29.0 and add `ActionCore` and `ActionSwiftUI` (and `ActionTesting` to the tests)
2. List every button that does work under `actions` in the catalog, with the reasons it can give, and regenerate the catalog
3. Make one `ActionReporter` at startup (`ActionReporter.analytics(analytics)`, or a closure that sends `ActionRecord.eventName` with `record.parameters` to your own sink)
4. For each listed button, move the conditions that hid or disabled it and the `guard … else { return }` lines in its handler into one `readiness` closure, and make the handler return an `ActionResult`
5. Replace the button with `ActionButton`, and give it the app's text for each reason
6. Replace `present(_:)` on `Paywall` with `open(_:)` behind buttons and `recommend(_:)` elsewhere
7. In the tests, run each action through `done` and each `blocked` reason once and check `ActionRecorder`

## Example: an AI weekly review

The weekly review card used to end in `guard … else { return }` when there was no practice this week, so the button looked dead. As an action, every path gives a result and a reason on the screen:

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

## Testing

```swift
import ActionTesting

let recorder = ActionRecorder()
let action = AppAction(.aiWeekly, reporter: recorder.reporter) { .done }
await action.run()
#expect(recorder.outcomes(.aiWeekly) == [.done])
```
