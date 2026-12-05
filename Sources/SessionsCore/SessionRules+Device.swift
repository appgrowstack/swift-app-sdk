import Foundation

extension SessionRules {
    package struct AccessibleView: Sendable, Equatable {
        package var className: String
        package var isTextInput: Bool
        package var identifier: String?
        package var isSymbolName: Bool

        package init(className: String, isTextInput: Bool = false, identifier: String?, isSymbolName: Bool = false) {
            self.className = className
            self.isTextInput = isTextInput
            self.identifier = identifier
            self.isSymbolName = isSymbolName
        }
    }

    package struct ScrollCandidate: Sendable, Equatable {
        package var width: Double
        package var height: Double
        package var contentHeight: Double
        package var isTextView: Bool

        package init(width: Double, height: Double, contentHeight: Double, isTextView: Bool = false) {
            self.width = width
            self.height = height
            self.contentHeight = contentHeight
            self.isTextView = isTextView
        }
    }

    package static let systemIdentifiers: Set<String> = ["PopoverDismissRegion"]
    package static let accessibleDepth = 8
    package static let tapSlop = 10.0

    package static func targetName(_ text: String) -> String? {
        var out = ""
        var gap = false
        for scalar in text.lowercased().unicodeScalars {
            if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
                if gap, !out.isEmpty { out.append("_") }
                out.unicodeScalars.append(scalar)
                gap = false
            } else {
                gap = true
            }
            if out.count >= 48 { break }
        }
        guard let first = out.unicodeScalars.first, ("a"..."z").contains(first) else { return nil }
        return String(out.prefix(48))
    }

    package static func isPrivateSystemClass(_ name: String) -> Bool {
        if name.hasPrefix("_Tt") { return name.contains("7SwiftUI") || name.contains("5UIKit") }
        return name.hasPrefix("_") || name.hasPrefix("SwiftUI._") || name.hasPrefix("UIKit._")
    }

    package static func isSystemIdentifier(_ identifier: String, className: String, isSymbolName: Bool) -> Bool {
        systemIdentifiers.contains(identifier) || isPrivateSystemClass(className) || isSymbolName
    }

    package static func accessibleName(_ chain: [AccessibleView]) -> String? {
        for view in chain.prefix(accessibleDepth) where !view.isTextInput {
            guard let identifier = view.identifier,
                  !isSystemIdentifier(identifier, className: view.className, isSymbolName: view.isSymbolName),
                  let name = targetName(identifier) else { continue }
            return name
        }
        return nil
    }

    package static func isSystemWindow(className: String) -> Bool {
        className.contains("Keyboard") || className.contains("TextEffects")
    }

    package static func isAlertWindow(className: String) -> Bool {
        className.contains("Alert")
    }

    package static func isTap(fromX: Double, fromY: Double, toX: Double, toY: Double) -> Bool {
        hypot(toX - fromX, toY - fromY) < tapSlop
    }

    package static func mainScrollView(_ candidates: [ScrollCandidate], windowWidth: Double) -> Int? {
        var best: (index: Int, area: Double)?
        for (index, candidate) in candidates.enumerated() {
            guard !candidate.isTextView, candidate.contentHeight > 0, candidate.width > windowWidth * 0.5 else { continue }
            let area = candidate.width * candidate.height
            if area > (best?.area ?? 0) { best = (index, area) }
        }
        return best?.index
    }

    package static func scrollSample(offsetY: Double, insetTop: Double, height: Double, contentHeight: Double) -> ScrollSample {
        ScrollSample(offsetY: offsetY + insetTop, height: height - insetTop, contentHeight: contentHeight)
    }

    package static func crashIsFromPreviousRun(periodEndMs: Int, previousStartedAt: Int?) -> Bool {
        guard let previousStartedAt else { return false }
        return periodEndMs >= previousStartedAt
    }

    package static func appVersion(_ value: String?) -> String {
        guard let value, value.range(of: #"^\d+\.\d+(\.\d+)?$"#, options: .regularExpression) != nil else { return "0.0" }
        return value
    }

    package static func build(_ value: String?) -> String {
        String((value ?? "0").prefix(32))
    }

    package static func lang(code: String?, script: String?) -> String {
        let lang = code ?? "en"
        if lang == "zh", let script { return "\(lang)-\(script)" }
        return lang
    }

    package static func region(_ value: String?) -> String {
        let region = value?.uppercased() ?? "ZZ"
        return region.range(of: "^[A-Z0-9]{2,3}$", options: .regularExpression) != nil ? region : "ZZ"
    }

    package static func modelIdentifier(simulated: String?, machine: String) -> String {
        if let simulated { return simulated }
        return machine.isEmpty ? "unknown" : String(machine.prefix(64))
    }
}
