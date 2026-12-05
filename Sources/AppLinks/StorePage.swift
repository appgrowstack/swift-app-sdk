import Foundation
#if os(iOS)
import StoreKit
import UIKit
#elseif os(macOS)
import AppKit
#endif

public struct StorePage: Sendable, Hashable {
    public let appID: String
    public let campaignToken: String?
    public let providerToken: String?

    public init(appID: String, campaignToken: String? = nil, providerToken: String? = nil) {
        self.appID = appID
        self.campaignToken = campaignToken
        self.providerToken = providerToken
    }

    public init?(url: URL) {
        guard url.scheme == "https", let host = url.host()?.lowercased(), host == "apps.apple.com" || host == "itunes.apple.com",
              let last = url.pathComponents.last, last.hasPrefix("id")
        else { return nil }
        let digits = String(last.dropFirst(2))
        guard (6...12).contains(digits.count), digits.allSatisfy(\.isASCIIDigit) else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 } }
        self.init(appID: digits, campaignToken: value("ct"), providerToken: value("pt"))
    }

    public var url: URL {
        var components = URLComponents(string: "https://apps.apple.com/app/id\(appID)")!
        var items: [URLQueryItem] = []
        if let providerToken { items.append(URLQueryItem(name: "pt", value: providerToken)) }
        if let campaignToken { items.append(URLQueryItem(name: "ct", value: campaignToken)) }
        items.append(URLQueryItem(name: "mt", value: "8"))
        components.queryItems = items
        return components.url!
    }

    #if os(iOS)
    public var productParameters: [String: Any] {
        var parameters: [String: Any] = [SKStoreProductParameterITunesItemIdentifier: NSNumber(value: Int64(appID) ?? 0)]
        if let campaignToken { parameters[SKStoreProductParameterCampaignToken] = campaignToken }
        if let providerToken { parameters[SKStoreProductParameterProviderToken] = providerToken }
        return parameters
    }
    #endif
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}

@MainActor
public enum StorePagePresenter {
    public static func open(_ url: URL) async -> Bool {
        guard let page = StorePage(url: url) else { return false }
        return await open(page)
    }

    public static func open(_ page: StorePage) async -> Bool {
        #if os(iOS)
        guard let presenter = frontmostViewController() else { return await UIApplication.shared.open(page.url) }
        let controller = SKStoreProductViewController()
        let delegate = DismissDelegate()
        controller.delegate = delegate
        objc_setAssociatedObject(controller, &DismissDelegate.key, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        do {
            try await controller.loadProduct(withParameters: page.productParameters)
        } catch {
            return await UIApplication.shared.open(page.url)
        }
        presenter.present(controller, animated: true)
        return true
        #elseif os(macOS)
        return NSWorkspace.shared.open(page.url)
        #else
        return false
        #endif
    }

    #if os(iOS)
    private static func frontmostViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.filter { $0.activationState == .foregroundActive }.flatMap(\.windows).first { $0.isKeyWindow }
            ?? scenes.flatMap(\.windows).first { $0.isKeyWindow }
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    private final class DismissDelegate: NSObject, SKStoreProductViewControllerDelegate {
        nonisolated(unsafe) static var key: UInt8 = 0

        func productViewControllerDidFinish(_ viewController: SKStoreProductViewController) {
            MainActor.assumeIsolated {
                viewController.presentingViewController?.dismiss(animated: true)
            }
        }
    }
    #endif
}
