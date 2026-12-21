# Sessions

Records what people do inside an iOS app, one session at a time: screens, taps, rage taps, quick backs, scroll depth, hangs and how each session ended.

English | [Japanese](sessions.ja.md)

## Features

- **Sessions split the usual way.** The app coming to the front starts one, and so does coming back after 30 minutes in the background. A launch in the background (a `BGTaskScheduler` task, a background fetch, a prewarm) starts none and records nothing; the person opening the app later starts a session of its own. The first session's `start` carries `first: true`: the first session this SDK records on the device, which is also true for someone who used the app before an update brought the SDK. Tell new people by the app's own first-open event
- **Time in the front.** `background` and `end` carry `foreground_ms`, the time the session spent in the front, so a session left in the background is not counted as long. What a task in the background records more than 30 minutes after the app went there does not join the session
- **Screens from your analytics events.** `screen_viewed` moves to its screen. Going back to the screen under the current one is a `pop`, recorded with `back` and, within 2 seconds of entering, `quick_back`. A screen the app closes itself (a sheet that closes once a long press is done) is not a quick back when the app calls `noteDismissByApp()` right before
- **Taps without touching your touches.** A recognizer on every window that never recognizes anything. Positions are 0–10000 of the window (iPad split windows included). `.sessionTarget("…")` names an element
- **Rage taps.** Three or more taps within 1 second and 30 pt of the first
- **Dead taps.** While the screen is recorded, a tap after which, for 1.5 seconds, no screen opened, no app event came and the picture did not change
- **Scroll depth.** The main scroll view's deepest point per screen, and named lists with `.sessionScroll("…")` and `.sessionRow(_:in:)`
- **How it ended.** `background_timeout`, `crashed` (MetricKit, also when the report comes late), `hung` (a watchdog thread), `killed` or `unknown`, decided at the next launch
- **Where it hung, why it crashed.** With a `SessionDiagnosticOutbox` given to `SessionCapture(sessions:diagnostics:)`, MetricKit's hang, CPU exception, slow launch and crash diagnostics go to its `SessionDiagnosticSink` with their call stack trees as MetricKit wrote them (binary UUIDs and offsets, to symbolicate with your dSYM). A hang report is matched to the session whose `hang` event started in the report's period with the nearest length. The tree is passed on as bytes and never opened on the device. Trees over 200 KB keep the attributed threads only, and a tree that is still too large, missing or broken is left out (`stack_trim` is `dropped`) while the rest is always sent. Up to 20 wait on the device for 7 days. A saved report that ended the app while it was being read is deleted at the next launch without being read, and one that was being sent is tried once more. A crash carries its cause in `meta` (`exceptionType`, `exceptionCode`, `signal`, `terminationReason`, and the Objective-C exception's name and class); the exception's message (`composedMessage`) is not sent because it can hold personal data. Without `diagnostics`, the outbox is made from the `sessions` sink when that sink is also a `SessionDiagnosticSink` (`stack.sessionSink()`). Read a diagnostic's kind from `SessionDiagnostic.type` (`SessionDiagnosticType`); `kind` only covers the three older kinds
- **Cannot keep the app from starting.** The capture saves a mark when it starts and removes it 5 seconds later. When the app ends before that twice in a row in the same version of the app and of the SDK, nothing is captured (sessions, recording, diagnostics) until the app is updated, and the system log says so. The app does nothing for this; `SessionCapture.isHeldBack` tells you. An app stopped from Xcode twice within 5 seconds counts too, until the next build
- **Your app's events, kept carefully.** Events of the shared catalog keep their values; your own events keep only the properties you list in `keepProps`.
- **Survives restarts and no network.** What is not sent yet is kept and sent later with the same batch number, so the receiver can drop duplicates
- **Marks.** Some events (`paywall_shown`, `purchase_completed`, `campaign_shown` and others) also make a mark, and `mark(_:ref:side:)` adds one without an event
- **No dependencies.** Foundation, Observation, UIKit and MetricKit; SwiftUI only in `SessionsSwiftUI`

The light record keeps no pixels; the recording (below) does. `.sessionMask()` and `.sessionNoCapture()` place marks it reads. The marks add no UIKit view, so they work inside `drawingGroup()`, shaders and `ImageRenderer`. A screen marked `.sessionNoCapture()` keeps the recording blank while it is shown and while it lies under the shown screen (a screen pushed on it, a sheet presented from it); alerts and action sheets keep it blank while they are up. `SessionCapture.blankReason(noCaptureScreens:)` gives the reason a frame taken now would be blank.

### Naming what was tapped

A tap takes the name of the smallest `.sessionTarget("…")` under the finger, or else the accessibility identifier of the control it hit. The system's own identifiers (an SF Symbol's name such as `pencil`, `PopoverDismissRegion`) are not used. The name is taken when the finger goes down, so a long press is named like a short tap even when it opens a sheet. While a sheet, a full screen cover, a popover or an alert is presented, only the targets on it count, so a button on a sheet does not take the name of a row under it. A UIKit view laid over the SwiftUI view (a tab bar) hides the targets under it.

A layer drawn over the screen in the same view (a dialog, an onboarding page or a picker in a `ZStack` or an `.overlay`) needs `.sessionLayer()` on its root, sized as the part of the screen it covers. While a layer is under the finger, only the targets inside it count; a tap on the layer where none of them is has no name, instead of the name of the row under it:

```swift
ZStack {
    HabitList()   // rows marked .sessionTarget("habit_row")
    if showTerms {
        ZStack {
            Color.black.opacity(0.3).ignoresSafeArea()
            TermsDialog()   // its button marked .sessionTarget("terms_agree")
        }
        .sessionLayer()
    }
}
```

When a screen closes itself after the person's action, call `noteDismissByApp()` right before closing it:

```swift
Button("Hold to finish") {}
    .onLongPressGesture {
        store.achieve(habit)
        AppSessions.current?.noteDismissByApp()  // the sheet closes itself: not a quick back
        dismiss()
    }
```

### Where the records go

`AppSessions` hands each batch to a `SessionSink`:

| Sink | What it does |
|---|---|
| `FileSessionSink` | One JSON line per batch in a file per session, oldest removed past a size limit. `files()` for a tester screen to share |
| `DebugSessionSink` | The last batches in memory (`batches`), each also printed |
| your own | `func send(_ batch: SessionBatch) async throws -> SessionSinkReply`. Throw to keep the batch for later; answer `.disabled` to stop the session |

### Testing

`SessionsTesting` has a clock that moves only when told (`FakeSessionClock`), an in-memory state store (`InMemorySessionStateStore`), ids in order (`SequenceSessionIDs`) and a recording sink (`RecordingSessionSink`). The rules are plain functions in `SessionRules`.

## Quick Start

```swift
import SessionsCapture
import SessionsCore
import SessionsSwiftUI
import SwiftUI

@main
struct MyApp: App {
    let sessions: AppSessions
    let capture: SessionCapture

    init() {
        sessions = AppSessions(sink: FileSessionSink(), channel: "appstore")  // keep the records on the device
        capture = SessionCapture(sessions: sessions)
        capture.start()  // once, at launch; the session starts when the app is in the front
    }

    var body: some Scene {
        WindowGroup {
            Button("Save") {}
                .sessionTarget("save_button")
                .onAppear { sessions.observe("screen_viewed", ["screen": .string("home")]) }
        }
    }
}
```

### Connecting to a server

This feature works on its own. To connect it to an AppGrowStack server, add the matching connector product from [AppGrowStack connectors](appgrowstack.md) instead of wiring a server here.

### Recording the screen

`SessionReplayRecorder` and `SessionCapture.startReplay(_:live:configuration:)` record the screen as frames: at most one a second (sooner after a new screen, a tap or a scroll that stops), drawn at 1pt to 1px and written as JPEG. Frames that look the same as the one before carry no image. Only what the app marks with `.sessionMask()` is painted black before a frame leaves the main thread, and secure-entry (password) fields always are; everything else, ordinary text fields, labels, images and web views included, is recorded as shown (`mask: .marked`, the only mode). Mark the views that hold private text. A frame whose parts to hide cannot be placed is dropped. Nothing is taken while a finger is down or a list is moving, in Low Power Mode, when the device is hot or under 20% of battery. When taking frames holds the main thread too long, frames are spaced out, and then the session's recording stops (`degraded`).

Frames go into segments (`.agsr`), kept on the device (with a size and age limit) and sent with a `SessionReplaySink` when the session's batch answer allows it: `record` sends everything, `buffer` keeps the last 60 seconds and sends them only when something went wrong in the session (a rage tap, a hang, a paywall closed without buying…). Segments go over Wi-Fi or another unmetered network; priority sessions also over a metered one, up to 3 MB a day. `SessionLiveStream` sends the same frames and the events at once while someone watches.

```swift
let sessions = AppSessions(sink: sessionSink, channel: "appstore")
let recorder = SessionReplayRecorder(sessions: sessions, sink: replaySink)
let live = SessionLiveStream(sessions: sessions, connector: liveConnector)  // optional
let capture = SessionCapture(sessions: sessions)
capture.start()
capture.startReplay(recorder, live: live, configuration: .init(mask: .marked, noCaptureScreens: ["photo_picker"]))
```

## API

Main types.

| Type | What it is |
|---|---|
| `AppSessions` | The light record. Feed it the lifecycle, screens, taps, scrolls and your events; it hands batches to a `SessionSink` |
| `SessionCapture` (`SessionsCapture`) | Feeds an `AppSessions` from UIKit, and starts the recording with `startReplay` |
| `.sessionTarget`, `.sessionLayer`, `.sessionScroll`, `.sessionMask`, `.sessionNoCapture` (`SessionsSwiftUI`) | Marks on your views |
| `SessionDiagnosticOutbox`, `SessionDiagnosticSink` | MetricKit's hang, CPU exception, slow launch and crash diagnostics, kept on the device until the sink takes them |
| `SessionLaunchGuard` | The mark that turns the capture off after two launches in a row that ended within seconds |
| `SessionSink`, `SessionReplaySink` | Where batches and recording segments go. `FileSessionSink` and `DebugSessionSink` need nothing else |
| `SessionReplayRecorder` | Turns frames into segments, keeps them and sends them |
| `SessionStateStore`, `SessionClock`, `SessionIDGenerating` | Ports for state between launches (`FileSessionStateStore`), time and ids |
| `SessionMarkRules`, `SessionRules` | Which events become marks, and the record's rules as pure functions |
| `SessionsTesting` | `FakeSessionClock`, `SequenceSessionIDs`, `InMemorySessionStateStore` and `RecordingSessionSink` |
