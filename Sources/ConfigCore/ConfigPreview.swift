public struct ConfigPreview: Sendable, Hashable {
    public let variants: [String: String]

    public init(_ variants: [String: String] = [:]) {
        self.variants = variants
    }

    public static let none = ConfigPreview()

    public var isEmpty: Bool { variants.isEmpty }
}
