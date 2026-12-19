import CampaignCore
import DebugCore
import Foundation

extension Paywall: DebugPaywallPresenting {
    public func explain(placement: String) async -> [DebugRow] {
        let preview = await presentationResult(placement)
        let entitlement = entitlements.current
        var rows = [
            DebugRow("shown", preview.shown.rawValue),
            DebugRow("fallback_gate", (campaignSet?.fallbackGate(placement) ?? .none).rawValue),
            DebugRow("entitled", entitlement.isPremium ? entitlement.source.rawValue : "no"),
            DebugRow("for_entitled", forEntitled.contains(placement) ? "yes" : "no"),
        ]
        if let campaign = preview.campaign { rows.append(DebugRow("campaign", campaign)) }
        if let gate = preview.gate { rows.append(DebugRow("gate", gate.rawValue)) }
        if let closeButton = preview.closeButton { rows.append(DebugRow("close_button", closeButton ? "shown" : "hidden")) }
        for window in offerWindows.all { rows.append(DebugRow("offer.\(window.offerID)", window.state.rawValue)) }
        return rows
    }
}

extension OfferWindows: DebugOfferClearing {
    public func debugOfferWindows() async -> [DebugOfferWindow] {
        let unsent = Set(unsent)
        return all.map { window in
            DebugOfferWindow(id: window.offerID, state: DebugOfferWindow.State(window.state), startedAt: window.startedAt, endsAt: window.endsAt,
                             synced: !unsent.contains(window.offerID))
        }
    }
}

extension DebugOfferWindow.State {
    init(_ state: OfferWindowState) {
        switch state {
        case .open: self = .open
        case .used: self = .used
        case .expired: self = .expired
        }
    }
}
