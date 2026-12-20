import Foundation
import Testing
@testable import CampaignCore

@Suite("時計が戻っても間隔の上限が0なら件を止めない")
struct ScreenLimitClockTests {
    static let setJSON = #"""
{"schema_version":1,"project":"chou-reset","version":4,"published_at":1797730784073,"policy":{"max_per_session":1,"max_per_day":1,"cache_hours":72,"global_holdout":false},"targets":{},"campaigns":[],"releases":{},"screen_campaigns":[{"schema_version":1,"id":"onboarding-end-hard","type":"screen","status":"active","title":"ハードペイウォール","purpose":"時計が戻っても出す","priority":100,"platforms":["ios"],"channels":["appstore","testflight","debug"],"starts_at":null,"ends_at":null,"placements":["onboarding_end"],"audience":null,"limits":{"max_shown":20,"min_hours_between":0,"after_dismiss_days":0,"after_action_days":null},"layer":"onboarding-end-paywall","holdout":null,"screen":"paywall_onboarding_end_v1","paywall":{"gate":"purchase","close_button":"if_follow_up","offering":"default"},"review":{"review_by":"2027-02-15","stop_if":{"shown_gte":200,"taps_lte":0},"comparison":"before_after","before_after":{"days":14,"event":"paywall_purchase_result","where":null},"decide_shown":200},"strategy":{"offer":"standard_plans","price_display":"annual_preselected","materials":["timeline"],"close":"close_then_offer"},"app_version":{"ios":{"min":"0.0","exclude":[]}}}],"screens":{"offer_envelope_v1":{"kind":"fullscreen","min_host":{"ios":"0.26.0","android":"0.26.0"},"fallback":"skip","facts":[],"close":"end","sha256":"fc68f05d6010eb16808cfef97aaed55040f451e4773d817e5e68bc028454099f","bytes":793409,"script_sha256":"jgFhyexMeGRBdYLAEDH4t/I7UiF4WELzAWYo3KZdRLk="},"annual_offer_v1":{"kind":"paywall","min_host":{"ios":"0.26.0","android":"0.26.0"},"fallback":"skip","facts":[],"close":"end","sha256":"0e0110ef85c9ca5bca72c627f3500b33ce8978022144ae3d89374d1399935ffa","bytes":830321,"script_sha256":"SWlJGdemEm3PlkesIyzIJlOnmhygSbExC8ms7n9VNZg="},"offer_confirm_v1":{"kind":"sheet","min_host":{"ios":"0.26.0","android":"0.26.0"},"fallback":"skip","facts":[],"sha256":"0e621ef79173c1e245eb2a80d0d8023a5745a053cb563727863ff4009a01d6fe","bytes":806749,"script_sha256":"nCQXgmI9SOAjjL3+ReNfqgk9QTWNaBFoeuJIYLjfTEA="},"paywall_onboarding_end_v1":{"kind":"paywall","min_host":{"ios":"0.26.0","android":"0.26.0"},"fallback":"skip","facts":["program_start","program_last"],"close":"start","sha256":"9169097ac0df0fb9d7208f93ff2164768b958f0094dd3b5e446555edd4012f77","bytes":828100,"script_sha256":"P8AUfaEjrjtYkfm7NUDQKRa2iNF++Z1LqFCbd03wbkk="}},"offerings":{"default":{"packages":[{"id":"$rc_annual","plan":"annual","ios":"choukatsu30_premium_annual"},{"id":"$rc_monthly","plan":"monthly","ios":"choukatsu30_premium_monthly"}]},"annual_offer":{"packages":[{"id":"$rc_annual","plan":"annual","ios":"choukatsu30_premium_annual_offer"}]}},"legal":{"terms":"https://choukatsu30.kurashinodougubako.com/terms","privacy":"https://choukatsu30.kurashinodougubako.com/privacy"},"placements":{"onboarding_end":{"fallback_gate":"purchase"},"after_decline":{"fallback_gate":"none"}}}
"""#

    func decide(history: CampaignHistory, now: Date) async throws -> CampaignScreenDecision {
        let registry = CampaignRegistry(placements: [], actions: [:], facts: [:], assets: [])
        guard case .loaded(let set, _) = CampaignSetLoader.load(Data(Self.setJSON.utf8), registry: registry) else {
            Issue.record("組を読めない")
            return .none
        }
        let context = CampaignContext(platform: "ios", appVersion: "1.0.0", build: "1", channel: "debug", lang: "ja", region: "JP",
                                      timeZone: TimeZone(identifier: "Asia/Tokyo")!)
        let input = CampaignDecisionInput(set: set, registry: registry, fetchedAt: now, now: now, context: context, person: "p",
                                          daysSinceFirstSeen: 0, history: history, sessionShown: 0,
                                          event: CampaignObservedEvent(name: "onboarding_end"))
        let ruling = await CampaignRules.decideScreen(input, placement: "onboarding_end") { _ in nil }
        return ruling.decision
    }

    @Test func 前に出した時刻が今より後でも間が0なら出す() async throws {
        let now = Date(timeIntervalSince1970: 1_797_549_121)
        let later = now.addingTimeInterval(2)
        let history = CampaignHistory(campaigns: ["onboarding-end-hard": CampaignRecord(shownCount: 1, lastShownAt: later, shownByAppVersion: ["1.0.0": 1],
                                                                         dismissedAt: later)],
                                      lastPopupAt: later)
        guard case .show(let choice) = try await decide(history: history, now: now) else {
            Issue.record("件が出ない")
            return
        }
        #expect(choice.campaign == "onboarding-end-hard")
    }
}

