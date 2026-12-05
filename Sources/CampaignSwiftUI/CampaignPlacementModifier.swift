import CampaignCore
import SwiftUI

public enum CampaignPresentationStyle: Sendable {
    case sheet
    #if os(iOS)
    case fullScreenCover
    #endif
}

extension View {
    public func campaignPlacement<P: CampaignPlacement, Content: View>(
        _ placement: P.Type,
        in engine: CampaignEngine,
        style: CampaignPresentationStyle = .sheet,
        isBusy: (@MainActor () -> Bool)? = nil,
        @ViewBuilder content: @escaping (CampaignOffer<P>) -> Content
    ) -> some View {
        modifier(CampaignPlacementModifier(engine: engine, style: style, isBusy: isBusy, content: content))
    }
}

struct CampaignPlacementModifier<P: CampaignPlacement, Body: View>: ViewModifier {
    let engine: CampaignEngine
    let style: CampaignPresentationStyle
    let isBusy: (@MainActor () -> Bool)?
    let content: (CampaignOffer<P>) -> Body

    private var item: Binding<CampaignOffer<P>?> {
        Binding(
            get: { engine.offer(P.self) },
            set: { newValue in
                guard newValue == nil, let presentation = engine.presenting, presentation.placement == P.name else { return }
                Task { await engine.dismiss(presentation, via: .swipeDown) }
            }
        )
    }

    func body(content view: Content) -> some View {
        let presented = view.onAppear { if let isBusy { engine.isBusy = isBusy } }
        switch style {
        case .sheet:
            presented.sheet(item: item) { offer in content(offer) }
        #if os(iOS)
        case .fullScreenCover:
            presented.fullScreenCover(item: item) { offer in content(offer) }
        #endif
        }
    }
}
