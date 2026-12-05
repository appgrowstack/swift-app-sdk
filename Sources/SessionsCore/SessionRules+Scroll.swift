import Foundation

extension SessionRules {
    package static func scrollDepth(_ samples: [ScrollSample]) -> ScrollDepth {
        ScrollDepth(maxRatio: samples.map(\.ratio).max() ?? 0, maxRow: samples.compactMap(\.row).max())
    }
}
