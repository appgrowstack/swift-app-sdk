import Foundation
import GoogleSignIn

public enum GoogleURLHandler {
    @discardableResult
    public static func handle(_ url: URL) -> Bool {
        GIDSignIn.sharedInstance.handle(url)
    }
}
