import CampaignCore

enum RemoteScreenModalStyle: Equatable {
    case fullScreen
    case largeSheet
    case resizableSheet
    case mediumFormSheet
    case pageSheet

    init(_ spec: RemoteScreenSpec) {
        switch spec.kind {
        case .paywall, .fullscreen:
            self = spec.presentsAsSheet ? .largeSheet : .fullScreen
        case .sheet:
            self = .resizableSheet
        case .modal:
            self = .mediumFormSheet
        case .card, .banner:
            self = .pageSheet
        }
    }
}
