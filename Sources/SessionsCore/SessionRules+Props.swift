import Foundation

extension SessionRules {
    package static func keepProps(source: EventSource, name: String, props: [String: SessionValue?],
                                 keepProps: [String: [String]]) -> KeptProps {
        let chosen: [String: SessionValue?]
        if source == .common || name.hasPrefix("campaign_") || name.hasPrefix("campaigns_") {
            chosen = props
        } else if let names = keepProps[name] {
            chosen = props.filter { names.contains($0.key) }
        } else {
            chosen = [:]
        }
        var kept: [String: SessionValue] = [:]
        var dropped = false
        for (key, value) in chosen {
            guard let value else { continue }
            if case .double(let number) = value, !number.isFinite { continue }
            if case .string(let text) = value, text.utf16.count > maxPropLength {
                dropped = true
                continue
            }
            kept[key] = value
        }
        return KeptProps(props: kept, propsDropped: dropped)
    }
}
