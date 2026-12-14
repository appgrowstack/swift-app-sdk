# Links

Tell where an install came from using only clues that leave no doubt, build short links on your own domain, and open an App Store product page without leaving your app.

[Japanese](links.ja.md)

`AttributionReporter` decides the source of an install once, on the first launch, and keeps the
answer. `ShortLink` builds and reads links on your domain, and `StorePagePresenter` shows another
app's product page in place.

## Features

- **Deterministic clues only.** The first launch uses the universal link that opened it and
  AdServices' attribution token, and the link the person pastes with the system paste button. No IP
  address, device fingerprint or click timing, and the clipboard only after the person's tap. With no
  clue the answer is `organic`
- **Decided on the device.** `DeviceAttributionResolver` reads the short link and utm of the opening
  URL on your domains, and asks Apple's attribution API with the AdServices token. Any
  `AttributionResolving` can take its place, for example one that asks a server
- **Once per install, retried until decided.** The reporter waits briefly on the first launch for the
  opening URL (`AttributionReporter.defaultURLGrace`, 3 seconds), then resolves. When offline or when
  Apple Ads has no answer yet, it resolves again on the next launch. The first answer is kept, so a
  link opened later never rewrites the source
- **Short links on your own domain.** `ShortLink` builds and reads `https://<domain>/l/<code>`
  (generated) and `https://<domain>/go/<code>` (named). Links are made on a server; the device only
  builds and reads them
- **The product page in place.** `StorePagePresenter.open(_:)` shows `SKStoreProductViewController`
  with the campaign token (`ct`) and provider token (`pt`), and falls back to the App Store app
- **No dependencies.** Foundation, plus StoreKit and AdServices where the platform has them

### What can and cannot be attributed on iOS

| Source | Attributed? |
|---|---|
| Apple Search Ads | Yes (AdServices token; Apple's attribution API answers) |
| Installed, never opened, then opened from a short link or your site | Yes (`opened_url`) |
| Short link, then App Store, then install and open | No. The App Store hands nothing to the installed app; `ct` only shows as a total in App Store Connect |
| `/app/` link, then App Store, then install, open and tap `LinkPasteButton` | Yes (`pasted_url`), and the app opens the link's route |
| Another app's promotion (`cross_promo`) | Not in the promoted app. Count `link_opened(kind=store_page)` in the promoting app and `ct` in App Store Connect |

## Quick Start

```swift
import AppLinks
import SwiftUI

@main
struct MyApp: App {
    @State private var attribution = AttributionReporter(
        installID: installID,                 // the id your analytics uses for this install
        appVersion: appVersion,
        resolver: DeviceAttributionResolver(domains: ["example.com"])
    )

    var body: some Scene {
        WindowGroup {
            RootView()
                .onOpenURL { attribution.noteOpenedURL($0) }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { attribution.noteOpenedURL(url) }
                }
                .task {                       // every launch; it resolves only until decided
                    if let source = await attribution.reportIfNeeded() {
                        print("Installed from", source.source, source.campaign ?? "")
                    }
                }
        }
    }
}
```

### Deep links into the app

`AppLinks` opens a screen of the app from `https://<domain>/app/<path>?c=<code>`. The screens the app
can open are the routes in the app's `links/routes.json`; put the same file in the app bundle.

- **One table with the server.** A URL goes to the route with the most fixed words; a value that does
  not fit the parameter's type, another domain, `http`, `/l/` and `/go/` are not a route. The same
  table decides the links the server makes, so the app and the server always agree
- **A route this version does not know** opens the start screen (`openStart`) and is counted with
  `unknown_route`
- **Routes that need a state** (`needs`: `onboarded`, `signed_in`, `premium`) wait in
  `pendingDestination` until `markReady(_:)` says the state is there, even across launches
- **Counted.** Every link that opens the app sends `link_opened` with `kind: app`, the link's `code`
  and the `route`. `facts` gives the values campaigns read on the device: `acq_channel`, `acq_kind`,
  `acq_campaign`, `acq_matched_by`, `acq_route`, `last_link_channel`, `last_link_route` and
  `days_since_link_open`
- **Custom scheme.** With `scheme` in `routes.json`, `<scheme>://app/<path>` opens the same route
  (the button "Open in the app" in the browsers of other apps)

```swift
import AppLinks
import SwiftUI

@main
struct MyApp: App {
    @State private var links: AppLinks

    init() {
        let links = AppLinks(
            routes: AppRoutes(webDomain: "example.com", file: try! AppRoutesFile()),   // links/routes.json in the app bundle
            attribution: Self.attribution,                                           // the AttributionReporter above, made first
            openStart: { Router.shared.popToRoot() },
            record: { event in Log.link(event.name, event.parameters) }
        )
        links.register(route: "habit_template") { Router.shared.push(.newHabit(template: $0.params["template"]!)) }
        links.register(route: "rewards") { _ in Router.shared.push(.rewards) }
        _links = State(initialValue: links)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .onOpenURL { links.handle(url: $0) }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { links.handle(url: url) }
                }
        }
    }
}

links.markReady(.onboarded)    // when onboarding ends, and at every launch after it
links.markReady(.signedIn)     // when signed in
```

Add your domain to Associated Domains. The domain's `apple-app-site-association` lists `/app/*` and
leaves out `/l/*` and `/go/*`.

```xml
<key>com.apple.developer.associated-domains</key>
<array>
    <string>applinks:example.com</string>
</array>
```

### Starting from the link after install

A person without the app taps the link, installs, and opens the app. The page the link shows copies
the URL when the person taps the App Store button. On the first launch `canOfferPaste` says whether
the clipboard holds a web URL without reading it (no paste banner). Show `LinkPasteButton` (the
system paste button) on the first screen only then. Only when the person taps it does the app read
the clipboard: a URL of your domain's `/app/` opens its route after `needs`, is sent as
`pasted_url`, and the first answer is held until the tap, the button leaves the screen, or
`markReady(.onboarded)`. `link_paste_offered` and `link_paste_tapped` (`matched`) count the step.
A destination in the server's answer (`Attribution.destination`) goes to `deliver(_:)` and opens the
same way, once, with `link_opened(kind: deferred)`.

```swift
struct WelcomeView: View {
    let links: AppLinks
    @State private var offerPaste = false

    var body: some View {
        VStack {
            if offerPaste {
                Text("Continue from your link")
                LinkPasteButton(links)
            }
        }
        .task { offerPaste = await links.canOfferPaste }
    }
}
```

### Short links and the product page

```swift
let link = ShortLink(domain: "example.com", code: "spring-sale")!   // https://example.com/go/spring-sale
if let opened = ShortLink(url: incomingURL) { route(opened.code) }

await StorePagePresenter.open(StorePage(appID: "1234567890", campaignToken: "spring-sale"))
```

As the `open_store_page` action of a campaign:

```swift
.openStorePage(providerToken: "123456") { url in await StorePagePresenter.open(url) }
```

### Connecting to a server

This feature works on its own. To connect it to an AppGrowStack server, add the matching connector product from [AppGrowStack connectors](appgrowstack.md) instead of wiring a server here.

## API

Main types.

| Type | What it is |
|---|---|
| `AttributionReporter` | Reports where this install came from, once, on the first launch |
| `AttributionResolving` | Decides the source from the collected clues: `DeviceAttributionResolver` on the device, or a connector |
| `AttributionStorage`, `AppleAdsTokenSource`, `AppleAdsAttributionLookup` | Ports for what is kept, the AdServices token and the Apple Ads lookup |
| `ShortLink` | A short link on your own domain |
| `StorePage`, `StorePagePresenter` | An App Store product page with campaign tokens, opened without leaving the app |
| `AppLinks` | Opens the app's routes from links, waits for `needs`, and counts `link_opened` |
| `AppRoutes`, `AppRoutesFile`, `AppRoute`, `AppRouteDestination` | The routes of `links/routes.json`, and the URL to route table (`match`, `url(for:code:)`, `preview(for:override:)`) |
| `LinkPasteButton`, `LinkClipboard` | The system paste button for the first launch, and the port that checks for a web URL without reading it |
| `AppLinksStorage` | What `AppLinks` keeps: the waiting route and the last link (`UserDefaultsAppLinksStorage`, `MemoryAppLinksStorage`) |
