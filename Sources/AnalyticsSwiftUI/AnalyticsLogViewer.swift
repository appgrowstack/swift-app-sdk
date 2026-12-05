import AnalyticsCore
import Foundation
import SwiftUI

@MainActor
@Observable
public final class AnalyticsLog {

    public struct Entry: Identifiable, Sendable {
        public let id = UUID()
        public let at: Date
        public let name: String
        public let detail: String
        public let kind: EventKind?
        public let dedup: DedupScope?

        public var isProperty: Bool { kind == nil }
    }

    public private(set) var entries: [Entry] = []

    private let limit: Int

    public init(limit: Int = 200) {
        self.limit = limit
    }

    public func record(_ event: any AnalyticsEvent) {
        let detail = event.parameters
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.description)" }
            .joined(separator: "  ")
        append(
            Entry(at: Date(), name: event.name, detail: detail, kind: event.kind, dedup: event.dedup)
        )
    }

    public func record(_ property: any AnalyticsUserProperty) {
        append(
            Entry(at: Date(), name: property.name, detail: property.value, kind: nil, dedup: nil)
        )
    }

    public func clear() {
        entries.removeAll()
    }

    public func count(of name: String) -> Int {
        entries.filter { $0.name == name }.count
    }

    private func append(_ entry: Entry) {
        entries.insert(entry, at: 0)
        if entries.count > limit {
            entries.removeLast(entries.count - limit)
        }
    }
}

public struct LoggingAnalytics: AnalyticsClient {

    private let log: AnalyticsLog

    public init(log: AnalyticsLog) {
        self.log = log
    }

    public func track(_ event: any AnalyticsEvent) {
        Task { @MainActor in log.record(event) }
    }

    public func setUserProperty(_ property: any AnalyticsUserProperty) {
        Task { @MainActor in log.record(property) }
    }
}

public struct AnalyticsLogViewer: View {

    private let log: AnalyticsLog

    @State private var query = ""
    @State private var showsPropertiesOnly = false

    public init(log: AnalyticsLog) {
        self.log = log
    }

    public var body: some View {
        List {
            if log.entries.isEmpty {
                ContentUnavailableView(
                    "No Events Yet",
                    systemImage: "waveform",
                    description: Text("Events appear here as they fire.")
                )
            } else {
                ForEach(visible) { entry in
                    row(entry)
                }
            }
        }
        .searchable(text: $query, prompt: "Filter by name")
        .navigationTitle("Analytics Log")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Toggle("Properties Only", isOn: $showsPropertiesOnly)
                    Button("Clear", role: .destructive) { log.clear() }
                        .disabled(log.entries.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
    }

    private var visible: [AnalyticsLog.Entry] {
        log.entries.filter { entry in
            if showsPropertiesOnly, !entry.isProperty { return false }
            guard !query.isEmpty else { return true }
            return entry.name.localizedCaseInsensitiveContains(query)
        }
    }

    @ViewBuilder
    private func row(_ entry: AnalyticsLog.Entry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(entry.name)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                Spacer(minLength: 0)
                let count = log.count(of: entry.name)
                if count > 1 {
                    Text("×\(count)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            }
            if !entry.detail.isEmpty {
                Text(entry.detail)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            HStack(spacing: 6) {
                Text(entry.at, format: .dateTime.hour().minute().second())
                if let kind = entry.kind, let dedup = entry.dedup {
                    Text("\(kind.rawValue) / \(dedup.rawValue)")
                } else {
                    Text("Property")
                }
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }
}
