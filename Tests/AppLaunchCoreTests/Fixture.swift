import AppLaunchCore

enum Screen: LaunchItem {
    case onboarding
    case notice(String)
    case trialOffer
    case question
    case otherQuestion
    case importBooks
    case deskCard

    var slot: LaunchSlot {
        switch self {
        case .onboarding: .onboarding
        case .notice: .notice
        case .trialOffer, .question, .otherQuestion: .followUp
        case .importBooks, .deskCard: .sheet
        }
    }
}
