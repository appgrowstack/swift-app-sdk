import ConfigCore
import ConfigTesting
import Foundation
import Testing

private func set(version: Int, headline: String) -> Data {
    Data(#"{"schema_version":1,"project":"reading-memory","version":\#(version),"published_at":0,"flags":{"paywall_headline":{"type":"string","default":"\#(headline)"}}}"#.utf8)
}

private let context = ConfigContext(appVersion: "2.4.0", build: "240", channel: "appstore", lang: "ja", region: "JP",
                                    firstSeenAt: Date(timeIntervalSince1970: 0), timeZone: TimeZone(identifier: "Asia/Tokyo")!)

struct RemoteConfigValuesTests {
    @Test func usesTheBundledSetUntilOneIsSavedAndTheFetchedSetFromTheNextLaunch() async {
        let storage = MemoryConfigStorage()
        let source = FakeConfigSetSource([.success(.fetched(set(version: 2, headline: "new"), etag: "\"v2\""))])
        let bundled = BundledConfigSetSource(data: set(version: 1, headline: "bundled"))
        let sink = RecordingConfigSink()
        let first = RemoteConfigValues(source: source, storage: storage, bundled: bundled, context: context, assignment: ConfigAssignment(id: "p1", source: .appTransaction), record: sink.record)
        #expect(first.string("paywall_headline", default: "app") == "bundled")
        #expect(await first.refresh())
        #expect(first.string("paywall_headline", default: "app") == "bundled")
        let next = RemoteConfigValues(source: source, storage: storage, bundled: bundled, context: context, assignment: ConfigAssignment(id: "p1", source: .appTransaction), record: sink.record)
        #expect(next.string("paywall_headline", default: "app") == "new")
        #expect(next.session.setVersion == 2)
        #expect(await next.refresh() == false)
        #expect(source.etags == [nil, "\"v2\""])
        #expect(storage.setData == set(version: 2, headline: "new"))
    }

    @Test func failuresKeepTheSavedSet() async {
        struct Offline: Error {}
        let storage = MemoryConfigStorage(set: set(version: 3, headline: "saved"), etag: "\"v3\"")
        let config = RemoteConfigValues(source: FakeConfigSetSource([.failure(Offline())]), storage: storage, context: context, assignment: ConfigAssignment(id: "p1", source: .appTransaction), record: { _ in })
        #expect(await config.refresh() == false)
        #expect(storage.setData == set(version: 3, headline: "saved"))
        #expect(config.string("paywall_headline", default: "app") == "saved")
    }

    @Test func typedReadsAndRecords() {
        let data = Data(#"""
        {"schema_version":1,"project":"reading-memory","version":5,"published_at":0,"flags":{
          "plans":{"type":"int","default":2,"rules":[{"when":{"fact":"days_since_first_seen","gte":3},"value":3}]},
          "ratio":{"type":"double","default":0.5},
          "on":{"type":"bool","default":true},
          "pages":{"type":"json","default":["welcome","goal"]},
          "premium_only":{"type":"bool","default":false,"rules":[{"when":{"fact":"is_premium","eq":true},"value":true}]}
        }}
        """#.utf8)
        let sink = RecordingConfigSink()
        let config = RemoteConfigValues(source: FakeConfigSetSource(), storage: MemoryConfigStorage(set: data), context: context,
                               facts: ["is_premium": .bool(true)], assignment: ConfigAssignment(id: "p1", source: .appTransaction), record: sink.record)
        #expect(config.int("plans", default: 0) == 3)
        #expect(config.double("ratio", default: 0) == 0.5)
        #expect(config.bool("on", default: false))
        #expect(config.json("pages", default: .array([])) == .array([.string("welcome"), .string("goal")]))
        #expect(config.decode("pages", default: [String]()) == ["welcome", "goal"])
        #expect(config.bool("premium_only", default: false))
        #expect(config.string("on", default: "x") == "x")
        #expect(sink.events == [.rejected(key: "on", reason: .typeMismatch, setVersion: 5)])
        #expect(ConfigSDK.name == "swift-app-config")
    }

    @Test func textAndColorReadsUseTheDeviceLanguageAndTheAppDefault() {
        let data = Data(#"""
        {"schema_version":1,"project":"gamification-app","version":4,"published_at":0,"flags":{
          "paywall.cta":{"type":"text","default":{"ja":"ごほうびを始める","en":"Start"}},
          "paywall.title":{"type":"text","default":{"en":"Unlock"}},
          "theme.accent":{"type":"color","default":{"light":"#E85D00","dark":"#FF9A40"}},
          "theme.line":{"type":"color","default":"#11223380"}
        }}
        """#.utf8)
        let sink = RecordingConfigSink()
        let config = RemoteConfigValues(source: FakeConfigSetSource(), storage: MemoryConfigStorage(set: data), context: context,
                               assignment: ConfigAssignment(id: "p1", source: .appTransaction), record: sink.record)
        #expect(config.text("paywall.cta", default: "続ける") == "ごほうびを始める")
        #expect(config.text("paywall.title", default: "開く") == "開く")
        #expect(config.read("paywall.title", as: .text, default: .null).source == .fallbackLang)
        let accent = config.color("theme.accent", default: ConfigColor(hex: "#000000")!)
        #expect(accent == ConfigColor(light: "#E85D00", dark: "#FF9A40"))
        #expect(accent.light.hex == "#E85D00")
        #expect(config.color("theme.line", default: ConfigColor(hex: "#000000")!).light.hex == "#11223380")
        #expect(config.color("theme.missing", default: ConfigColor(hex: "#0A0B0C")!).json == .string("#0A0B0C"))
        #expect(sink.events.isEmpty)
    }

    @Test func colorsParseOnlyHexAndLightDarkPairs() {
        #expect(ConfigColor(.string("orange")) == nil)
        #expect(ConfigColor(.string("#FF7A00"))?.light.red == 1)
        #expect(ConfigColor(.object(["light": .string("#FFFFFF")])) == nil)
        #expect(ConfigColor(.object(["light": .string("#FFFFFF"), "dark": .string("#000000"), "x": .null])) == nil)
        #expect(ConfigKey.isValid("onboarding.final.title"))
        #expect(!ConfigKey.isValid("a.b.c.d.e"))
        #expect(!ConfigKey.isValid("Paywall"))
    }

    @Test func theBundledSourceAnswersNotModifiedForItsOwnETag() async throws {
        let bundled = BundledConfigSetSource(data: set(version: 1, headline: "a"))
        #expect(try await bundled.fetch(etag: nil) == .fetched(set(version: 1, headline: "a"), etag: bundled.etag))
        #expect(try await bundled.fetch(etag: bundled.etag) == .notModified)
        await #expect(throws: BundledConfigSetSource.Missing.self) { try await BundledConfigSetSource(resource: "nothing").fetch(etag: nil) }
    }
}
