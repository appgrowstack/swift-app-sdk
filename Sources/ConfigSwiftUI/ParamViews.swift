import ConfigCore
import SwiftUI

enum ParamShown {
    static func text(_ key: String, in config: RemoteConfigValues?) -> String? {
        guard let config else { return nil }
        let read = config.read(key, as: .text, default: .null)
        config.expose(key)
        return read.value.string
    }

    static func color(_ key: String, in config: RemoteConfigValues?) -> ConfigColor? {
        guard let config else { return nil }
        let read = config.read(key, as: .color, default: .null)
        config.expose(key)
        return ConfigColor(read.value)
    }
}

extension Text {
    public init(param key: String, default defaultValue: LocalizedStringKey) {
        if let text = ParamShown.text(key, in: RemoteConfigValues.current) {
            self.init(verbatim: text)
        } else {
            self.init(defaultValue)
        }
    }

    public init<S: StringProtocol>(param key: String, default defaultValue: S) {
        self.init(verbatim: ParamShown.text(key, in: RemoteConfigValues.current) ?? String(defaultValue))
    }
}

extension Color {
    public init(param key: String, default defaultValue: Color) {
        if let color = ParamShown.color(key, in: RemoteConfigValues.current) {
            self.init(color)
        } else {
            self = defaultValue
        }
    }

    public init(_ color: ConfigColor) {
        #if os(watchOS)
        self.init(components: color.dark)
        #elseif canImport(UIKit)
        self.init(uiColor: UIColor { traits in
            UIColor(components: traits.userInterfaceStyle == .dark ? color.dark : color.light)
        })
        #elseif canImport(AppKit)
        self.init(nsColor: NSColor(name: nil) { appearance in
            NSColor(components: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? color.dark : color.light)
        })
        #else
        self.init(components: color.light)
        #endif
    }

    init(components: ConfigColor.Components) {
        self.init(.sRGB, red: components.red, green: components.green, blue: components.blue, opacity: components.alpha)
    }
}

#if canImport(UIKit) && !os(watchOS)
extension UIColor {
    convenience init(components: ConfigColor.Components) {
        self.init(red: components.red, green: components.green, blue: components.blue, alpha: components.alpha)
    }
}
#elseif canImport(AppKit)
extension NSColor {
    convenience init(components: ConfigColor.Components) {
        self.init(srgbRed: components.red, green: components.green, blue: components.blue, alpha: components.alpha)
    }
}
#endif

struct ExposesParam: ViewModifier {
    let keys: [String]

    func body(content: Content) -> some View {
        content.onAppear {
            guard let config = RemoteConfigValues.current else { return }
            for key in keys { config.expose(key) }
        }
    }
}

extension View {
    public func exposesParam(_ keys: String...) -> some View {
        modifier(ExposesParam(keys: keys))
    }
}
