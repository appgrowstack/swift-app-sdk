import RulesCore
import Testing

struct AppVersionTests {
    @Test func versions() {
        #expect(AppVersion("3.10") == AppVersion(major: 3, minor: 10))
        #expect(AppVersion("3.3.0")! < AppVersion("3.10.0")!)
        #expect(AppVersion("3.x") == nil)
        #expect(AppVersion("") == nil)
        #expect(AppVersion("3.3.0.1") == AppVersion(major: 3, minor: 3))
        #expect(AppVersion("+3.3") == nil)
    }

    @Test func anUnreadableVersionIsNormalizedToZero() {
        #expect(AppVersion.normalized("3.2") == "3.2")
        #expect(AppVersion.normalized("2.4.1") == "2.4.1")
        #expect(AppVersion.normalized("3.2.0.1") == "3.2.0")
        #expect(AppVersion.normalized("3.2-beta") == "0.0")
        #expect(AppVersion.normalized("2.4.1-beta") == "0.0")
        #expect(AppVersion.normalized("3") == "0.0")
        #expect(AppVersion.normalized("") == "0.0")
        #expect(AppVersion.normalized(nil) == "0.0")
    }

    @Test func appVersions() {
        #expect(AppVersion(appVersion: "3.3") == AppVersion(major: 3, minor: 3))
        #expect(AppVersion(appVersion: "3.3.0") == AppVersion(major: 3, minor: 3))
        #expect(AppVersion(appVersion: "3") == nil)
        #expect(AppVersion(appVersion: "3.x") == nil)
        #expect(AppVersion(appVersion: "3.3.0.1") == nil)
        #expect(AppVersion(appVersion: "3..0") == nil)
        #expect(AppVersion(appVersion: "+3.3") == nil)
    }

    @Test func ranges() throws {
        let range = try #require(AppVersionRange(.object([
            "min": .string("3.3.0"), "exclude": .array([.string("3.4"), .string("3.5.1")]), "note": .string("ignored"),
        ])))
        #expect(range.contains(AppVersion("3.3.0")!))
        #expect(range.contains(AppVersion("3.99.1")!))
        #expect(range.contains(AppVersion("4.0.0")!))
        #expect(!range.contains(AppVersion("3.2.9")!))
        #expect(!range.contains(AppVersion("3.4.0")!))
        #expect(!range.contains(AppVersion("3.5.1")!))
        #expect(range.contains(AppVersion("3.5.0")!))
    }

    @Test func unreadableRanges() {
        #expect(AppVersionRange(.string(">=3.3.0")) == nil)
        #expect(AppVersionRange(.object(["min": .string("3.3.0")])) == nil)
        #expect(AppVersionRange(.object(["min": .string("3"), "exclude": .array([])])) == nil)
        #expect(AppVersionRange(.object(["min": .string("3.3.0"), "exclude": .array([.string("4")])])) == nil)
        #expect(AppVersionRange(.object(["min": .string("3.3.0"), "exclude": .array([.int(4)])])) == nil)
    }

    @Test func platforms() {
        #expect(AppVersionRange.platforms(.object([:])) == [:])
        #expect(AppVersionRange.platforms(nil) == nil)
        #expect(AppVersionRange.platforms(.string(">=3.3.0")) == nil)
        #expect(AppVersionRange.platforms(.object(["ios": .string(">=3.3.0")])) == nil)
        #expect(AppVersionRange.platforms(.object([
            "ios": .object(["min": .string("3.3"), "exclude": .array([])]),
        ])) == ["ios": AppVersionRange(min: AppVersion(major: 3, minor: 3))])
    }
}
