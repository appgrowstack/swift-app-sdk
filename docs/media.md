# Media

Show images, Lottie files, videos and sounds that you can change without an app update, with the
image you shipped in the app as the fallback.

[Japanese](media.ja.md)

The app reads media by a logical name such as `home.hero`. The SDK reads a catalog, picks the one
file that fits this device (appearance, group, country, language, width and format), downloads it
once, checks its SHA-256 and keeps it on the device. When nothing fits or the download fails, the
app's bundled image is shown and nothing is shown to the user.

## Features

- **One name, many files.** A name has candidates for light and dark, groups, countries and
  languages. The best match wins: appearance 8, group 4, country 2, language 1. On a tie the
  candidate written first wins
- **The right size and format.** AVIF when the device reads it, WebP otherwise. The smallest width
  that is at least the display width times the screen scale, or the largest
- **Fast after the first launch.** The catalog is saved with its ETag. The saved catalog is used
  for the whole launch; a new catalog is used from the next launch (or at once on the very first
  launch). Keys marked `prefetch` are downloaded right after the catalog
- **On the device.** Files are saved by SHA-256 in the caches folder. Over 200 MB, files that are
  not in the catalog go first, oldest first
- **Premium files.** Files only for paying users are downloaded with a short signed URL. The SDK
  asks for it with the user token and reuses it until it is about to expire
- **Fallbacks.** `MediaImage` shows the bundled image named `media_<name with . as _>`
  (`media_home_hero`) until a file is ready, and keeps it when nothing fits
- **Measurement.** `media_failed` goes to your analytics once per key, reason and catalog version
  in a launch. Reasons: `unknown_key`, `no_variant`, `download_failed`, `hash_mismatch`,
  `not_entitled`, `kind_mismatch`

## Quick Start

```swift
import MediaAppGrowStack
import MediaCore
import MediaSwiftUI
import SwiftUI

let media = stack.startMedia(
    userToken: { try? await session.userToken() },
    record: { failure in analytics.track(name: failure.name, props: failure.props) }
)

struct HomeView: View {
    var body: some View {
        MediaImage(name: "home.hero")
            .task { await media.refresh() }
    }
}

func playRain() async {
    guard let url = await media.file("sound.rain_premium", kind: .audio).url else { return }
    player.play(url)
}
```

Call `refresh()` at launch and when the app comes back to the front. `MediaImage` measures its own
width and reads the color scheme and the display scale.

### Lottie, video and sound

`media.file(_:kind:)` downloads the whole file and returns its local URL. Give that URL to the
player you already use. Videos and sounds play only after the whole file is saved, so a signed URL
that expires does not stop playback.

### Without AppGrowStack

`MediaCore` takes any `MediaCatalogSource`, `MediaDownloader` and `MediaPrivateURLSource`.
`MediaPicker.pick(_:device:)` is the pure choice of a candidate and a file.

## API

| Type | What it does |
|---|---|
| `MediaLibrary` | Reads and saves the catalog (`refresh()`), prefetches, picks (`pick`), returns a saved file (`cachedFile`) or downloads it (`file`), cleans the cache (`cleanUp()`). `MediaLibrary.current` is the one `startMedia` installed |
| `MediaImage(name:fallback:contentMode:)` (`MediaSwiftUI`) | The image view. `fallback` defaults to `Image(MediaBundled.name(for: name))` |
| `MediaResult` | `.file(URL)` or `.fallback(MediaFailureReason)` |
| `MediaFailure` | `media_failed` with `key`, `reason` and `catalogVersion` |
| `MediaPicker`, `MediaDevice`, `MediaPick` | The candidate and file choice |
| `MediaCatalog`, `MediaEntry`, `MediaVariant`, `MediaFile` | The catalog |
| `MediaFileStore` | The files by SHA-256 and the 200 MB limit |
| `MediaBundled.name(for:)` | The name of the bundled fallback |
| `stack.startMedia(...)` (`MediaAppGrowStack`) | The library with the AppGrowStack catalog, downloads and signed URLs |
