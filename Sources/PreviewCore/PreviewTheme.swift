import Foundation

public enum PreviewTheme {
    public static let open = "<style data-ags-theme>"
    static let close = "</style>"

    public static func applying(_ css: String, to html: String) -> String? {
        guard let start = html.range(of: open), let end = html.range(of: close, range: start.upperBound..<html.endIndex) else { return nil }
        let safe = css.replacingOccurrences(of: "</style", with: "", options: .caseInsensitive)
        return html.replacingCharacters(in: start.upperBound..<end.lowerBound, with: safe)
    }

    public static func css(_ theme: PreviewThemeCSS, variant: String?) -> String? {
        guard let variant else { return theme.base }
        return theme.variants[variant]
    }
}
