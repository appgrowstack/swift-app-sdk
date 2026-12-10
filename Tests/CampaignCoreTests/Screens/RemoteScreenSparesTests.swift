import CampaignCore
import Testing

@Test func inlineKindsTakeTheInlineSpare() {
    #expect(RemoteScreenSpareSlot(.card) == .inline)
    #expect(RemoteScreenSpareSlot(.banner) == .inline)
    #expect(RemoteScreenSpareSlot(.paywall) == .presented)
    #expect(RemoteScreenSpareSlot(.sheet) == .presented)
}

@Test func takingTheInlineSpareKeepsThePaywallSpare() {
    var spares = RemoteScreenSpares<String>()
    spares.warm(.presented) { "paywall" }
    spares.warm(.inline) { "card" }
    #expect(spares.take(.inline) == "card")
    #expect(spares.has(.presented))
    #expect(spares.take(.presented) == "paywall")
    #expect(spares.take(.presented) == nil)
}

@Test func warmingTwiceKeepsTheFirstSpare() {
    var spares = RemoteScreenSpares<Int>()
    var made = 0
    spares.warm(.presented) { made += 1; return made }
    spares.warm(.presented) { made += 1; return made }
    #expect(made == 1)
    #expect(spares.take(.presented) == 1)
}
