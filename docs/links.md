# Links

Tell where an install came from using only clues that leave no doubt, build short links on your own domain, and open an App Store product page without leaving your app.

[Japanese](links.ja.md)

`AttributionReporter` decides the source of an install once, on the first launch, and keeps the
answer. `ShortLink` builds and reads links on your domain, and `StorePagePresenter` shows another
app's product page in place.

## Features

- **Deterministic clues only.** The first launch uses the universal link that opened it and
  AdServices' attribution token. No IP address, device fingerprint, click timing or clipboard. With
  neither clue the answer is `organic`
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
