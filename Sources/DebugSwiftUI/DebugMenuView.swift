import DebugCore
import SwiftUI

public struct DebugMenuView: View {
    @Bindable var menu: DebugMenu

    public init(menu: DebugMenu) {
        self.menu = menu
    }

    public var body: some View {
        NavigationStack {
            DebugMenuList(menu: menu)
                .navigationTitle(menu.text.menuTitle)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(menu.text.close) { menu.close() }
                    }
                }
        }
    }
}

struct DebugMenuList: View {
    let menu: DebugMenu

    var body: some View {
        Form {
            ForEach(DebugItemGroup.allCases, id: \.self) { group in
                let items = menu.items.filter { $0.group == group }
                if !items.isEmpty {
                    Section(menu.text.group(group)) {
                        ForEach(items) { item in
                            DebugItemRow(menu: menu, item: item)
                                .accessibilityIdentifier(item.id)
                        }
                    }
                }
            }
        }
    }
}

struct DebugItemRow: View {
    let menu: DebugMenu
    let item: DebugItem
    @State private var confirming = false
    @State private var copied = false

    var title: String { menu.title(item) }

    var body: some View {
        switch item.kind {
        case .board:
            NavigationLink(title) { DebugBoardView(menu: menu, id: item.id, title: title) }
        case .export:
            Button(copied ? "\(title) — \(menu.text.copied)" : title) {
                Task {
                    DebugPasteboard.copy(await menu.exportText())
                    copied = true
                }
            }
        case .internalDevice:
            Toggle(title, isOn: Binding(get: { menu.isInternalDevice }, set: { menu.setInternalDevice($0) }))
        case .entitlementOverride:
            DebugEntitlementRow(menu: menu, title: title)
        case .purchaseSimulation:
            Toggle(title, isOn: Binding(get: { menu.overrides.purchaseSimulation }, set: { menu.setPurchaseSimulation($0) }))
        case .presentPlacement:
            NavigationLink(title) {
                DebugChoiceList(title: title, load: { await menu.connection.placements() }) { placement in
                    Task { await menu.present(placement: placement) }
                }
            }
        case .presentCampaign:
            NavigationLink(title) {
                DebugChoiceList(title: title, load: { menu.connection.campaigns().map(\.id) }) { campaign in
                    Task { await menu.present(campaign: campaign) }
                }
            }
        case .presentScreen:
            NavigationLink(title) { DebugScreenPlacementList(menu: menu, title: title) }
        case .presentLink:
            DebugLinkRow(menu: menu, title: title)
        case .reset(let id):
            destructive { await menu.reset(id) }
        case .resetEverything:
            destructive { await menu.resetEverything() }
        case .clock:
            DebugClockRow(menu: menu, title: title)
        case .experimentPin:
            NavigationLink(title) { DebugExperimentList(menu: menu, title: title) }
        case .offersClear:
            destructive { await menu.clearOffers() }
        case .source:
            DebugSourceRow(menu: menu, title: title)
        case .scenario(let id):
            Button(title) { Task { await menu.apply(scenario: id) } }
        }
    }

    private func destructive(_ action: @escaping @MainActor () async -> Void) -> some View {
        Button(title, role: .destructive) { confirming = true }
            .confirmationDialog(menu.text.resetPrompt(title), isPresented: $confirming, titleVisibility: .visible) {
                Button(menu.text.confirm, role: .destructive) { Task { await action() } }
                Button(menu.text.cancel, role: .cancel) {}
            }
    }
}

struct DebugBoardView: View {
    let menu: DebugMenu
    let id: String
    let title: String
    @State private var rows: [DebugRow] = []

    var body: some View {
        DebugRowsList(rows: rows)
            .navigationTitle(title)
            .toolbar {
                ToolbarItem {
                    Button(menu.text.reload) { Task { await load(refresh: true) } }
                }
            }
            .task { await load(refresh: false) }
    }

    private func load(refresh: Bool) async {
        if refresh { await menu.connection.refresh() }
        rows = await menu.board(id)
    }
}

struct DebugRowsList: View {
    let rows: [DebugRow]

    var body: some View {
        List(rows) { row in
            VStack(alignment: .leading, spacing: 2) {
                Text(row.label).font(.caption).foregroundStyle(.secondary)
                Text(row.value).font(.system(.body, design: .monospaced)).textSelection(.enabled)
            }
        }
    }
}

struct DebugChoiceList: View {
    let title: String
    let load: @MainActor () async -> [String]
    let pick: (String) -> Void
    @State private var choices: [String] = []

    var body: some View {
        List(choices, id: \.self) { choice in
            Button(choice) { pick(choice) }
        }
        .navigationTitle(title)
        .task { choices = await load() }
    }
}

struct DebugScreenPlacementList: View {
    let menu: DebugMenu
    let title: String
    @State private var screens: [String] = []

    var body: some View {
        List(screens, id: \.self) { screen in
            NavigationLink(screen) {
                DebugChoiceList(title: screen, load: { await menu.connection.placements() }) { placement in
                    Task { await menu.present(screen: screen, placement: placement) }
                }
            }
        }
        .navigationTitle(title)
        .task { screens = await menu.connection.screens() }
    }
}

struct DebugEntitlementRow: View {
    let menu: DebugMenu
    let title: String

    var body: some View {
        let current = menu.overrides.entitlement
        let products = menu.connection.products()
        VStack(alignment: .leading) {
            Picker(title, selection: Binding(get: { current?.kind }, set: { kind in
                menu.setEntitlement(kind.map { DebugEntitlementOverride(kind: $0, productID: current?.productID ?? products.first) })
            })) {
                Text(menu.text.actual).tag(DebugEntitlementOverride.Kind?.none)
                ForEach(DebugEntitlementOverride.Kind.allCases, id: \.self) { kind in
                    Text(menu.text.entitlement(kind)).tag(Optional(kind))
                }
            }
            if let current, current.kind != .free, !products.isEmpty {
                Picker(menu.text.product, selection: Binding(get: { current.productID ?? "" }, set: { product in
                    menu.setEntitlement(DebugEntitlementOverride(kind: current.kind, productID: product.isEmpty ? nil : product))
                })) {
                    Text(menu.text.none).tag("")
                    ForEach(products, id: \.self) { Text($0).tag($0) }
                }
            }
        }
    }
}

struct DebugClockRow: View {
    let menu: DebugMenu
    let title: String
    @State private var date = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent(title, value: menu.text.offset(menu.overrides.clockOffset))
            HStack {
                ForEach(Array(zip(DebugClockRules.steps, [menu.text.addHour, menu.text.addDay, menu.text.addWeek, menu.text.addMonth])),
                        id: \.0) { step, label in
                    Button(label) { menu.changeClock(.add(seconds: step)) }.buttonStyle(.bordered)
                }
            }
            HStack {
                DatePicker(menu.text.setDate, selection: $date).labelsHidden()
                Button(menu.text.setDate) { menu.changeClock(.set(at: date)) }.buttonStyle(.bordered)
                Button(menu.text.resetClock) { menu.changeClock(.reset) }.buttonStyle(.bordered)
            }
        }
    }
}

struct DebugExperimentList: View {
    let menu: DebugMenu
    let title: String

    var body: some View {
        Form {
            ForEach(menu.connection.experiments()) { experiment in
                Picker(experiment.id, selection: Binding(get: { menu.overrides.experiments[experiment.id] ?? "" }, set: { variant in
                    menu.pin(experiment: experiment.id, variant: variant.isEmpty ? nil : variant)
                })) {
                    Text(menu.text.none).tag("")
                    ForEach(experiment.variants, id: \.self) { Text($0).tag($0) }
                }
            }
        }
        .navigationTitle(title)
    }
}

struct DebugLinkRow: View {
    let menu: DebugMenu
    let title: String
    @State private var link = ""

    var body: some View {
        VStack(alignment: .leading) {
            Text(title)
            HStack {
                TextField(menu.text.linkPlaceholder, text: $link)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                Button(menu.text.open) { _ = menu.open(link: link) }.disabled(link.isEmpty)
            }
        }
    }
}

struct DebugSourceRow: View {
    let menu: DebugMenu
    let title: String
    @State private var kind = "production"
    @State private var url = "http://127.0.0.1:8787"

    var body: some View {
        VStack(alignment: .leading) {
            Picker(title, selection: $kind) {
                Text(menu.text.production).tag("production")
                Text(menu.text.staging).tag("staging")
                Text(menu.text.local).tag("local")
            }
            if kind == "local" {
                TextField("URL", text: $url).textFieldStyle(.roundedBorder).autocorrectionDisabled()
            }
            Button(menu.text.restartNote) {
                let source: DebugSource? = switch kind {
                case "staging": .staging
                case "local": URL(string: url).map(DebugSource.local)
                default: nil
                }
                Task { await menu.setSource(source) }
            }
        }
        .onAppear {
            switch menu.overrides.source {
            case .staging?: kind = "staging"
            case .local(let value)?:
                kind = "local"
                url = value.absoluteString
            case nil: kind = "production"
            }
        }
    }
}
