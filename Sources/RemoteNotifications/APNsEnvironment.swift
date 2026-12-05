public enum APNsEnvironment: String, Sendable, Codable, CaseIterable {
    case sandbox
    case production

    public static var current: APNsEnvironment {
        #if DEBUG
        .sandbox
        #else
        .production
        #endif
    }
}
