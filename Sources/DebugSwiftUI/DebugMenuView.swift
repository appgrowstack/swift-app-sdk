import DebugCore
import SwiftUI
#if canImport(StoreKit) && os(iOS)
import StoreKit
#endif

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
            Section {
                DebugLabel(title: menu.summary, icon: menu.isChanged ? DebugIcon("wrench.and.screwdriver.fill", .orange) : DebugIcon("checkmark.circle.fill", .green))
                    .accessibilityIdentifier("debug.summary")
            }
            ForEach(DebugSection.allCases, id: \.self) { section in
                let items = menu.items.filter { $0.section == section }
                if !items.isEmpty {
                    Section {
                        ForEach(items) { item in
                            DebugItemRow(menu: menu, item: item)
                        }
                    } header: {
                        Text(menu.text.section(section))
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct DebugIcon: Hashable {
    let symbol: String
    let color: Color

    init(_ symbol: String, _ color: Color) {
        self.symbol = symbol
        self.color = color
    }

    static func of(_ item: DebugItem) -> DebugIcon {
        switch item.kind {
        case .entitlementOverride: DebugIcon("crown.fill", .orange)
        case .clock: DebugIcon("calendar", .red)
        case .purchaseSimulation: DebugIcon("cart.fill", .green)
        case .sandboxRefund: DebugIcon("arrow.uturn.backward.circle.fill", .orange)
        case .experimentPin: DebugIcon("slider.horizontal.3", .purple)
        case .presentPlacement: DebugIcon("mappin", .indigo)
        case .presentScreen: DebugIcon("rectangle.stack.fill", .teal)
        case .presentCampaign: DebugIcon("megaphone.fill", .pink)
        case .presentLink: DebugIcon("link", .blue)
        case .reset(DebugReset.onboarding): DebugIcon("arrow.counterclockwise", .blue)
        case .reset(DebugResets.overrides): DebugIcon("arrow.uturn.backward", .gray)
        case .reset, .offersClear: DebugIcon("trash.fill", .red)
        case .resetEverything: DebugIcon("exclamationmark.triangle.fill", .red)
        case .internalDevice: DebugIcon("iphone", .gray)
        case .export: DebugIcon("doc.on.doc.fill", .gray)
        case .source: DebugIcon("server.rack", .gray)
        case .scenario: DebugIcon("wand.and.stars", .purple)
        case .board: board(item.id)
        }
    }

    private static func board(_ id: String) -> DebugIcon {
        switch id {
        case DebugItemID.boardEntitlement: DebugIcon("person.crop.circle.fill", .orange)
        case DebugItemID.boardTraces: DebugIcon("list.bullet", .blue)
        case DebugItemID.boardExplain: DebugIcon("magnifyingglass", .indigo)
        case DebugItemID.boardEvents: DebugIcon("paperplane.fill", .green)
        case DebugItemID.boardCampaigns: DebugIcon("megaphone", .pink)
        case DebugItemID.boardOffers: DebugIcon("timer", .yellow)
        case DebugItemID.boardSet: DebugIcon("square.and.arrow.down.fill", .teal)
        case DebugItemID.boardSessions: DebugIcon("video.fill", .red)
        default: DebugIcon("info.circle.fill", .gray)
        }
    }
}

struct DebugIconTile: View {
    let icon: DebugIcon

    var body: some View {
        Image(systemName: icon.symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 29, height: 29)
            .background(icon.color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct DebugLabel: View {
    let title: String
    let icon: DebugIcon

    var body: some View {
        Label {
            Text(title)
        } icon: {
            DebugIconTile(icon: icon)
        }
    }
}

struct DebugItemRow: View {
    let menu: DebugMenu
    let item: DebugItem
    @State private var confirming = false
    @State private var copied = false

    var title: String { menu.title(item) }
    var label: DebugLabel { DebugLabel(title: title, icon: .of(item)) }

    var body: some View {
        content.accessibilityIdentifier(item.id)
    }

    @ViewBuilder
    private var content: some View {
        switch item.kind {
        case .board:
            NavigationLink { DebugBoardView(menu: menu, id: item.id, title: title) } label: { label }
        case .export:
            Button {
                Task {
                    DebugPasteboard.copy(await menu.exportText())
                    copied = true
                }
            } label: {
                LabeledContent { if copied { Text(menu.text.copied) } } label: { label }
            }
            .tint(.primary)
        case .internalDevice:
            Toggle(isOn: Binding(get: { menu.isInternalDevice }, set: { menu.setInternalDevice($0) })) { label }
        case .entitlementOverride:
            DebugEntitlementRows(menu: menu, label: label)
        case .purchaseSimulation:
            Toggle(isOn: Binding(get: { menu.overrides.purchaseSimulation }, set: { menu.setPurchaseSimulation($0) })) { label }
        case .sandboxRefund:
            DebugRefundRow(menu: menu, label: label)
        case .presentPlacement:
            NavigationLink {
                DebugChoiceList(title: title, load: { await menu.connection.placements() }) { placement in
                    Task { await menu.present(placement: placement) }
                }
            } label: { label }
        case .presentCampaign:
            NavigationLink {
                DebugChoiceList(title: title, load: { menu.connection.campaigns().map(\.id) }) { campaign in
                    Task { await menu.present(campaign: campaign) }
                }
            } label: { label }
        case .presentScreen:
            NavigationLink { DebugScreenPlacementList(menu: menu, title: title) } label: { label }
        case .presentLink:
            NavigationLink { DebugLinkPage(menu: menu, title: title) } label: { label }
        case .reset(let id):
            destructive { await menu.reset(id) }
                .disabled(id == DebugResets.overrides && menu.overrides.isEmpty)
        case .resetEverything:
            destructive { await menu.resetEverything() }
        case .clock:
            NavigationLink { DebugClockPage(menu: menu, title: title) } label: {
                LabeledContent { Text(menu.text.offset(menu.overrides.clockOffset)) } label: { label }
            }
        case .experimentPin:
            NavigationLink { DebugExperimentList(menu: menu, title: title) } label: { label }
        case .offersClear:
            destructive { await menu.clearOffers() }
        case .source:
            NavigationLink { DebugSourcePage(menu: menu, title: title) } label: {
                LabeledContent { Text(menu.text.source(menu.overrides.source)) } label: { label }
            }
        case .scenario(let id):
            Button { Task { await menu.apply(scenario: id) } } label: { label }
                .tint(.primary)
        }
    }

    private func destructive(_ action: @escaping @MainActor () async -> Void) -> some View {
        Button(role: item.kind == .resetEverything ? .destructive : nil) { confirming = true } label: { label }
            .tint(item.kind == .resetEverything ? .red : .primary)
            .confirmationDialog(title, isPresented: $confirming, titleVisibility: .visible) {
                Button(menu.text.confirm, role: .destructive) { Task { await action() } }
                Button(menu.text.cancel, role: .cancel) {}
            } message: {
                Text(menu.text.cannotUndo)
            }
    }
}

struct DebugRefundRow: View {
    let menu: DebugMenu
    let label: DebugLabel

    var body: some View {
        Button {
            Task { await menu.askForRefund() }
        } label: {
            LabeledContent { if let result = menu.refundResult { Text(menu.text.refund(result)) } } label: { label }
        }
        .tint(.primary)
        .disabled(menu.isAskingForRefund)
        #if canImport(StoreKit) && os(iOS)
        .refundRequestSheet(for: menu.purchaseToRefund ?? 0,
                            isPresented: Binding(get: { menu.purchaseToRefund != nil }, set: { if !$0 { menu.endRefund(nil) } })) { answer in
            menu.endRefund(Self.result(answer))
        }
        #endif
    }

    #if canImport(StoreKit) && os(iOS)
    private static func result(_ answer: Result<StoreKit.Transaction.RefundRequestStatus, StoreKit.Transaction.RefundRequestError>) -> DebugRefundResult {
        switch answer {
        case .success(.success): .requested
        case .success: .cancelled
        case .failure(.duplicateRequest): .alreadyRequested
        case .failure: .failed
        }
    }
    #endif
}

struct DebugEntitlementRows: View {
    let menu: DebugMenu
    let label: DebugLabel

    var body: some View {
        let current = menu.overrides.entitlement
        let products = menu.connection.products()
        Picker(selection: Binding(get: { current?.kind }, set: { kind in
            menu.setEntitlement(kind.map { DebugEntitlementOverride(kind: $0, productID: current?.productID ?? products.first) })
        })) {
            Text(menu.text.actual).tag(DebugEntitlementOverride.Kind?.none)
            ForEach(DebugEntitlementOverride.Kind.allCases, id: \.self) { kind in
                Text(menu.text.entitlement(kind)).tag(Optional(kind))
            }
        } label: { label }
        .pickerStyle(.menu)
        if let current, current.kind != .free, !products.isEmpty {
            Picker(selection: Binding(get: { current.productID ?? "" }, set: { product in
                menu.setEntitlement(DebugEntitlementOverride(kind: current.kind, productID: product.isEmpty ? nil : product))
            })) {
                Text(menu.text.none).tag("")
                ForEach(products, id: \.self) { Text($0).tag($0) }
            } label: {
                DebugLabel(title: menu.text.product, icon: DebugIcon("shippingbox.fill", .orange))
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("debug.entitlement.product")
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

struct DebugClockPage: View {
    let menu: DebugMenu
    let title: String
    @State private var date = Date()

    var body: some View {
        Form {
            Section {
                LabeledContent(menu.text.date, value: menu.text.offset(menu.overrides.clockOffset))
            }
            Section {
                ForEach(Array(zip(DebugClockRules.steps, [menu.text.addHour, menu.text.addDay, menu.text.addWeek, menu.text.addMonth])),
                        id: \.0) { step, label in
                    Button(label) { menu.changeClock(.add(seconds: step)) }
                }
            }
            Section {
                DatePicker(menu.text.date, selection: $date)
                Button(menu.text.setDate) { menu.changeClock(.set(at: date)) }
            }
            Section {
                Button(menu.text.resetClock) { menu.changeClock(.reset) }
                    .disabled(menu.overrides.clockOffset == 0)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(title)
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
        .formStyle(.grouped)
        .navigationTitle(title)
    }
}

struct DebugLinkPage: View {
    let menu: DebugMenu
    let title: String
    @State private var link = ""

    var body: some View {
        Form {
            Section {
                TextField(menu.text.linkPlaceholder, text: $link)
                    .autocorrectionDisabled()
                Button(menu.text.open) { _ = menu.open(link: link) }.disabled(link.isEmpty)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(title)
    }
}

struct DebugSourcePage: View {
    let menu: DebugMenu
    let title: String
    @State private var kind = "production"
    @State private var url = "http://127.0.0.1:8787"

    var body: some View {
        Form {
            Section {
                Picker(title, selection: $kind) {
                    Text(menu.text.production).tag("production")
                    Text(menu.text.staging).tag("staging")
                    Text(menu.text.local).tag("local")
                }
                .pickerStyle(.inline)
                .labelsHidden()
                if kind == "local" {
                    TextField("URL", text: $url).autocorrectionDisabled()
                }
            }
            Section {
                Button(menu.text.restartNote) {
                    let source: DebugSource? = switch kind {
                    case "staging": .staging
                    case "local": URL(string: url).map(DebugSource.local)
                    default: nil
                    }
                    Task { await menu.setSource(source) }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(title)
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
