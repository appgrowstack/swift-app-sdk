# Talk

Send what a person wrote in their own words and get the answer as cards you draw yourself, one at a time.

[Japanese](talk.ja.md)

A chat answers with text that people have to read. Talk answers with a few typed cards: words to say, steps, a
choice, a plan with a date, the next question. Your app draws each card with its own views.

## Features

- **Nine typed cards.** `TalkCard` is an enum: `reflect`, `lines`, `steps`, `options`, `tip`, `plan`, `summary`, `ask`
  and `help`. A card this version does not know is skipped
- **Cards arrive one by one.** `answers(to:)` is a stream of `TalkAnswer`. Each value has every card so far
- **Help stays.** When the answer fails, the cards that arrived are kept. Keep showing them, above all `help`
- **A reason you can show.** `TalkFailure` is `offline`, `limited`, `signedOut` or `unavailable`. An answer that takes more
  than 20 seconds ends as `unavailable`
- **The device keeps the talk.** The server does not remember it. Pass earlier turns in `past`, and what you already asked in
  `notes`. `TalkAsk` keeps only the newest turns and cuts long text
- **No dependencies.** Foundation only

## Quick Start

```swift
import SwiftUI
import TalkCore

struct AdviceView: View {
    let client: TalkClient
    @State private var answer = TalkAnswer()

    var body: some View {
        List(answer.cards, id: \.self) { card in
            switch card {
            case .lines(let card): ForEach(card.items, id: \.self) { Text($0.line) }
            case .help(let card): ForEach(card.links, id: \.self) { Link($0.label, destination: $0.url) }
            default: Text(card.plainText)
            }
        }
        .task {
            let ask = TalkAsk(task: "consult", text: "I go quiet at dinners", lang: "en", now: .now)
            for await latest in client.answers(to: ask) { answer = latest }
        }
    }
}
```

To continue, pass the first call as `thread` and the last call as `after`.

```swift
let next = TalkAsk(task: "consult", text: reply, lang: "en", now: .now,
                   past: [.init(text: first, cards: answer.cards)],
                   turn: answer.call.map { .init(thread: $0, after: $0) })
```

Keep a link to a help line on the screen at all times. Without a connection no card arrives.

### Connecting to a server

`TalkTransport` is the port to your server. To connect it to an AppGrowStack server, add `TalkAppGrowStack` and call
`stack.talk(userToken:)` (see [AppGrowStack connectors](appgrowstack.md)).

## API

Main types.

| Type | What it is |
|---|---|
| `TalkClient` | Asks, and gives the answer as a stream |
| `TalkAsk`, `TalkAsk.Past`, `TalkAsk.Turn` | What the person wrote, what was said before, and which answer this continues |
| `TalkAnswer`, `TalkFailure` | The cards so far, and how it ended |
| `TalkCard` | One card. `plainText` is its words |
| `TalkTransport` | The port to the server |
