import MediaCore
import Testing

struct MediaLangTests {
    @Test func traditionalChineseIsNotSimplified() {
        #expect(MediaLang.matches(["zh-Hant"], "zh-TW"))
        #expect(!MediaLang.matches(["zh-Hans"], "zh-Hant-HK"))
        #expect(MediaLang.matches(["zh-Hans"], "zh"))
    }

    @Test func regionsAndLegacyCodesMatchTheLanguage() {
        #expect(MediaLang.matches(["en"], "en-GB"))
        #expect(MediaLang.matches(["id"], "in_ID"))
        #expect(!MediaLang.matches(["ja"], "en"))
        #expect(!MediaLang.matches(["ja"], nil))
    }

    @Test func theBundledNameReplacesDots() {
        #expect(MediaBundled.name(for: "home.hero") == "media_home_hero")
        #expect(MediaBundled.name(for: "onboarding.coin_v2") == "media_onboarding_coin_v2")
    }
}
