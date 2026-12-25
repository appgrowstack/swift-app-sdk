import AppEnvironment
@testable import AppGrowStackCore
import Foundation
import RulesCore
import os
import Testing

final class FakeHTTP: AppGrowStackHTTP, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []
    var answer: (Int, String) = (200, "{}")

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (status, body) = lock.withLock { () -> (Int, String) in
            requests.append(request)
            return answer
        }
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

let app = AppGrowStackApp(version: "3.3.0", build: "120", environment: AppEnvironment(reason: .appStore), lang: "ja", region: "JP")

func stack(
    server: AppGrowStackServer = .production,
    installID: String = "A1B2C3D4-0000-4000-8000-00000000000F",
    firstSeenAt: Date? = nil,
    storage: MemoryAppGrowStackStorage = MemoryAppGrowStackStorage(),
    http: FakeHTTP = FakeHTTP(),
    now: Date = Date(timeIntervalSince1970: 1_800_000_000)
) -> AppGrowStack {
    AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: [SigningKey(id: "k1", publicKey: Data(count: 32))], server: server, installID: installID, assignment: { nil }, storefront: { nil },
                 firstSeenAt: firstSeenAt, app: app, storage: storage, deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"),
                 http: http, meStore: MemoryAppGrowStackMeStore(), now: { now })
}

struct AppGrowStackTests {
    @Test func theStackKeepsAtMostTwoSigningKeys() {
        let keys = (1...3).map { SigningKey(id: "k\($0)", publicKey: Data(count: 32)) }
        let s = AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: keys, installID: "i1", assignment: { nil }, storefront: { nil }, app: app,
                             storage: MemoryAppGrowStackStorage(), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"), http: FakeHTTP())
        #expect(s.signingKeys == Array(keys.prefix(2)))
        #expect(s.misconfiguration == nil)
    }

    @Test func onlyTheProductionServerNeedsSigningKeys() {
        #expect(AppGrowStack.misconfiguration(server: .production, signingKeys: []) == .signingKeysMissing)
        #expect(AppGrowStack.misconfiguration(server: .staging, signingKeys: []) == nil)
    }

    #if os(macOS) && DEBUG
    @Test func aDebugBuildStopsWithoutSigningKeysOnTheProductionServer() async {
        await #expect(processExitsWith: .failure) {
            _ = AppGrowStack(publicKey: "pk_KUdMabcdefghijklmnopqrst", signingKeys: [], installID: "i1", assignment: { nil }, storefront: { nil },
                             app: AppGrowStackApp(version: "1.0", build: "1", environment: AppEnvironment(reason: .simulator), lang: "ja"),
                             storage: MemoryAppGrowStackStorage(), deviceStore: MemoryAppGrowStackDeviceStore(deviceID: "abc"))
        }
    }
    #endif

    @Test func installIDIsLowercasedAndIsThePerson() {
        let s = stack()
        #expect(s.installID == "a1b2c3d4-0000-4000-8000-00000000000f")
        #expect(s.person() == "a1b2c3d4-0000-4000-8000-00000000000f")
    }

    @Test func adoptedPersonReplacesTheInstallID() {
        let storage = MemoryAppGrowStackStorage()
        let s = stack(storage: storage)
        let person = s.person
        s.adopt(AppGrowStackIdentity(personID: "a1b2c3d4-0000-4000-8000-000000000001", merged: true))
        #expect(person() == "a1b2c3d4-0000-4000-8000-000000000001")
        #expect(storage.personID == "a1b2c3d4-0000-4000-8000-000000000001")
        #expect(stack(storage: storage).person() == "a1b2c3d4-0000-4000-8000-000000000001")
    }

    @Test func aChangeOfPersonIsToldOnceAndTheSamePersonIsNot() {
        let s = stack(storage: MemoryAppGrowStackStorage(personID: "uid:a"))
        let told = OSAllocatedUnfairLock(initialState: [String?]())
        s.onPersonChange { told.withLock { $0.append(s.adoptedPerson) } }
        s.adopt(AppGrowStackIdentity(personID: "uid:a", merged: false))
        s.adopt(AppGrowStackIdentity(personID: "not valid", merged: false))
        #expect(told.withLock { $0 }.isEmpty)
        s.adopt(AppGrowStackIdentity(personID: "uid:b", merged: false))
        s.adopt(AppGrowStackIdentity(personID: "uid:b", merged: false))
        s.forgetPerson()
        s.forgetPerson()
        s.forgetIdentity()
        #expect(told.withLock { $0 } == ["uid:b", nil])
        s.adopt(AppGrowStackIdentity(personID: "uid:a", merged: false))
        s.forgetIdentity()
        #expect(told.withLock { $0 } == ["uid:b", nil, "uid:a", nil])
    }

    @Test(arguments: [200, 404]) func mergedPeopleAreAskedTwentyAtATimeAndARefusalIsNotAskedAgain(_ status: Int) async throws {
        let http = FakeHTTP()
        http.answer = (status, #"{"merged_from":["uid:p01","uid:stranger"]}"#)
        let s = stack(http: http)
        let from = Set((1...21).map { "uid:p" + ($0 < 10 ? "0" : "") + String($0) })
        #expect(await s.findMergedPeople(from: from) == [])
        #expect(http.requests.isEmpty)
        s.adopt(AppGrowStackIdentity(personID: "uid:u1", merged: false))
        for _ in 0..<2 { #expect(await s.findMergedPeople(from: from) == (status == 200 ? ["uid:p01"] : [])) }
        #expect(http.requests.count == 2)
        let last = try #require(http.requests.last)
        let body = try #require(try JSONSerialization.jsonObject(with: last.httpBody ?? Data()) as? [String: Any])
        #expect(body["person_id"] as? String == "uid:u1")
        #expect(body["from"] as? [String] == ["uid:p21"])
        #expect(last.value(forHTTPHeaderField: "AppGrowStack-Install") == s.installID)
        #expect(last.httpMethod == "POST")
    }

    @Test func thePersonHeaderIsKeptAndNeverAdoptedHasNone() {
        let storage = MemoryAppGrowStackStorage()
        #expect(stack(storage: storage).personHeader == nil)
        stack(storage: storage).adopt(AppGrowStackIdentity(personID: "uid:a", merged: false))
        #expect(stack(storage: storage).personHeader == "uid:a")
        stack(storage: storage).forgetPerson()
        #expect(stack(storage: storage).personHeader == "none")
    }

    @Test func forgettingThePersonKeepsWhatBelongsToTheInstall() {
        let storage = MemoryAppGrowStackStorage(personID: "uid:a")
        let firstSeen = Date(timeIntervalSince1970: 1_700_000_000)
        storage.firstSeenAt = firstSeen
        let s = stack(storage: storage)
        s.forgetPerson()
        #expect(s.adoptedPerson == nil)
        #expect(storage.personID == "none")
        #expect(stack(storage: storage).adoptedPerson == nil)
        #expect(storage.firstSeenAt == firstSeen)
        #expect(s.person() == "a1b2c3d4-0000-4000-8000-00000000000f")
    }

    @Test func malformedPersonIDsAreIgnored() {
        let s = stack(storage: MemoryAppGrowStackStorage(personID: "Not A Person"))
        #expect(s.person() == "a1b2c3d4-0000-4000-8000-00000000000f")
        s.adopt(AppGrowStackIdentity(personID: "uid:bad id", merged: false))
        #expect(s.person() == "a1b2c3d4-0000-4000-8000-00000000000f")
        s.adopt(AppGrowStackIdentity(personID: "uid:abc_1", merged: false))
        #expect(s.person() == "uid:abc_1")
    }

    @Test func identityDecodesTheSessionAnswer() throws {
        let identity = try JSONDecoder().decode(AppGrowStackIdentity.self, from: Data(#"{"person_id":"uid:u1","merged":false}"#.utf8))
        #expect(identity == AppGrowStackIdentity(personID: "uid:u1", merged: false))
        let merged = try JSONDecoder().decode(AppGrowStackIdentity.self, from: Data(#"{"person_id":"uid:u1","merged":true,"merged_from":"uid:u0"}"#.utf8))
        #expect(merged == AppGrowStackIdentity(personID: "uid:u1", merged: true, mergedFrom: "uid:u0"))
        let none = try JSONDecoder().decode(AppGrowStackIdentity.self, from: Data(#"{"person_id":"uid:u1","merged":false,"merged_from":null}"#.utf8))
        #expect(none == identity)
    }

    @Test func rootURLsPerEnvironment() {
        #expect(AppGrowStackServer.production.baseURL.absoluteString == "https://api.appgrowstack.com")
        #expect(AppGrowStackServer.staging.baseURL.absoluteString == "https://api-staging.appgrowstack.com")
        #expect(AppGrowStackServer.local(URL(string: "http://127.0.0.1:8787")!).baseURL.absoluteString == "http://127.0.0.1:8787")
    }

    @Test func requestsCarryTheKeyAndTheClientHeader() async throws {
        let http = FakeHTTP()
        let s = stack(server: .staging, http: http)
        let request = s.request("GET", "/v1/support/articles", query: [URLQueryItem(name: "lang", value: "zh-Hant")],
                                sdk: "swift-app-support", version: "0.2.0")
        _ = try await s.send(request)
        let sent = try #require(http.requests.first)
        #expect(sent.httpMethod == "GET")
        #expect(sent.url?.absoluteString == "https://api-staging.appgrowstack.com/v1/support/articles?lang=zh-Hant")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer pk_KUdMabcdefghijklmnopqrst")
        #expect(sent.value(forHTTPHeaderField: "AppGrowStack-Client") == "ios/3.3.0/swift-app-support/0.2.0")
        #expect(sent.value(forHTTPHeaderField: "AppGrowStack-Device") == s.deviceHash)
        #expect(sent.value(forHTTPHeaderField: "AppGrowStack-Install") == "a1b2c3d4-0000-4000-8000-00000000000f")
        #expect(sent.value(forHTTPHeaderField: "AppGrowStack-Environment") == "production/app_store")
        #expect(s.clientHeader(sdk: "swift-app-sessions", version: "0.1.0").wholeMatch(of: /(ios|android)\/\d+\.\d+(\.\d+)?\/[a-z][a-z0-9-]{1,40}\/\d+\.\d+\.\d+/) != nil)
    }

    @Test func deviceHashIsTheKeyAndTheDeviceIDHashed() {
        #expect(AppGrowStack.deviceHash(publicKey: "pk_test", deviceID: "abc") == "019c2453551530342433732c677ebdc4884cb460f82c50210db34be67c48bf49")
        let s = stack()
        #expect(s.deviceHash == AppGrowStack.deviceHash(publicKey: "pk_KUdMabcdefghijklmnopqrst", deviceID: "abc"))
        #expect(s.deviceHash.wholeMatch(of: /[0-9a-f]{64}/) != nil)
    }

    @Test func theDeviceIDIsMadeOnceAndKept() {
        let store = MemoryAppGrowStackDeviceStore()
        let first = store.deviceID()
        #expect(store.deviceID() == first)
    }

    @Test func firstSeenIsTheEarliestAndIsKept() {
        let storage = MemoryAppGrowStackStorage()
        let first = stack(storage: storage, now: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(first.firstSeenAt == Date(timeIntervalSince1970: 1_800_000_000))

        let later = stack(storage: storage, now: Date(timeIntervalSince1970: 1_900_000_000))
        #expect(later.firstSeenAt == Date(timeIntervalSince1970: 1_800_000_000))

        let backdated = stack(firstSeenAt: Date(timeIntervalSince1970: 1_700_000_000), storage: storage)
        #expect(backdated.firstSeenAt == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(storage.firstSeenAt == Date(timeIntervalSince1970: 1_700_000_000))

        let ignored = stack(firstSeenAt: Date(timeIntervalSince1970: 1_750_000_000), storage: storage)
        #expect(ignored.firstSeenAt == Date(timeIntervalSince1970: 1_700_000_000))
    }

    @Test func thePublicKeyIsReadOnlyWhenItLooksLikeOne() {
        #expect(AppGrowStack.publicKey(raw: " pk_KUdMabcdefghijklmnopqrst\n") == "pk_KUdMabcdefghijklmnopqrst")
        #expect(AppGrowStack.publicKey(raw: "$(APPGROWSTACK_PUBLIC_KEY)") == nil)
        #expect(AppGrowStack.publicKey(raw: "") == nil)
        #expect(AppGrowStack.publicKey(raw: nil) == nil)
        #expect(AppGrowStack.publicKey(bundle: Bundle(for: FakeHTTP.self)) == nil)
    }

    @Test func installedAtIsNotInTheFuture() {
        guard let installed = AppGrowStack.installedAt() else { return }
        #expect(installed <= Date())
    }

    @Test func versionIsCutToThreeParts() {
        #expect(AppGrowStackApp.current(environment: AppEnvironment(reason: .simulator), bundle: Bundle(for: FakeHTTP.self)).version.split(separator: ".").count <= 3)
    }
}

struct AppGrowStackAnswerTests {
    @Test func oneTableForEveryConnector() {
        for status in [200, 201, 202, 204] { #expect(AppGrowStackAnswer(status: status) == .accepted) }
        for status in [401, 403, 408, 429, 500, 502, 503] { #expect(AppGrowStackAnswer(status: status) == .retryLater) }
        for status in [400, 404, 409, 413, 422] { #expect(AppGrowStackAnswer(status: status) == .rejected) }
    }
}

struct AppGrowStackActivityTests {
    @Test func keepsTheNewestWithinTheLimits() {
        let activity = AppGrowStackActivity()
        for i in 0 ..< 25 {
            activity.record(.init(name: "e\(i)", at: Date(timeIntervalSince1970: Double(i)), props: ["i": .int(i)]))
        }
        for i in 0 ..< 12 {
            activity.record(.init(campaign: "c\(i)", setVersion: 3, at: Date(timeIntervalSince1970: Double(i))))
        }
        #expect(activity.events.count == AppGrowStackActivity.eventLimit)
        #expect(activity.events.first?.name == "e24")
        #expect(activity.events.last?.name == "e5")
        #expect(activity.campaigns.count == AppGrowStackActivity.campaignLimit)
        #expect(activity.campaigns.first?.campaign == "c11")
    }
}
