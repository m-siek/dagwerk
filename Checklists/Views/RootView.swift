//
//  RootView.swift
//  Checklists
//

import SwiftUI
import CoreData

enum SidebarSection: Hashable, Identifiable, CaseIterable {
    case users, templates, itemTemplates, labels, vendors, products, scan, orders, stock, wishlist, checklists, repeatingTasks, history, settings
    var id: Self { self }

    var titleKey: String {
        switch self {
        case .users:          "sidebar.users"
        case .templates:      "sidebar.templates"
        case .itemTemplates:  "sidebar.itemTemplates"
        case .labels:         "sidebar.labels"
        case .vendors:        "sidebar.vendors"
        case .products:       "sidebar.products"
        case .scan:           "sidebar.scan"
        case .orders:         "sidebar.orders"
        case .stock:          "sidebar.stock"
        case .wishlist:       "sidebar.wishlist"
        case .checklists:     "sidebar.checklists"
        case .repeatingTasks: "sidebar.repeating"
        case .history:        "sidebar.history"
        case .settings:       "sidebar.settings"
        }
    }

    var systemImage: String {
        switch self {
        case .users:          "person.2"
        case .templates:      "doc.on.doc"
        case .itemTemplates:  "rectangle.stack"
        case .labels:         "tag"
        case .vendors:        "building.2"
        case .products:       "shippingbox"
        case .scan:           "camera.viewfinder"
        case .orders:         "cart"
        case .stock:          "archivebox"
        case .wishlist:       "list.star"
        case .checklists:     "checklist"
        case .repeatingTasks: "arrow.triangle.2.circlepath"
        case .history:        "clock.arrow.circlepath"
        case .settings:       "gear"
        }
    }
}

extension SidebarSection {
    /// Non-admin staff mode: only the surfaces they need to work and configure
    /// themselves. Everything else (Templates, Vendors, Products, Orders,
    /// Stock, the active Checklists list, Users) is admin-only. The wishlist is
    /// open to everyone, because the wishes are heard at the counter rather
    /// than in the office; closing one out is still admin-gated inside the
    /// view. Repeating Tasks stays first, since `ensureValidSelection` lands a
    /// non-admin on whatever leads this list.
    static func visible(forAdmin isAdmin: Bool) -> [SidebarSection] {
        guard !isAdmin else { return allCases }
        return [.repeatingTasks, .wishlist, .history, .settings]
    }
}

/// Sidebar selection. The Products, Stock, and Repeating nodes have a flat
/// top-level entry plus per-record children, so a single `SidebarSection?`
/// isn't enough.
enum SidebarSelection: Hashable {
    case section(SidebarSection)
    case productsVendor(NSManagedObjectID)
    case stockVendor(NSManagedObjectID)
    case repeatingList(NSManagedObjectID)
}

struct RootView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var router: AppRouter

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \Vendor.companyName, ascending: true)],
        animation: .default)
    private var allVendors: FetchedResults<Vendor>

    @FetchRequest(
        sortDescriptors: [
            NSSortDescriptor(key: "vendor.companyName", ascending: true),
            NSSortDescriptor(keyPath: \Product.designation, ascending: true)
        ],
        predicate: NSPredicate(format: "orderLines.@count > 0 AND isArchived == NO"),
        animation: .default)
    private var productsInStock: FetchedResults<Product>

    private var vendorsWithStock: [Vendor] {
        var seen = Set<NSManagedObjectID>()
        var result: [Vendor] = []
        for product in productsInStock {
            guard let vendor = product.vendor else { continue }
            if seen.insert(vendor.objectID).inserted {
                result.append(vendor)
            }
        }
        return result
    }

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \RepeatingTaskList.name, ascending: true)],
        animation: .default)
    private var repeatingLists: FetchedResults<RepeatingTaskList>

    @State private var productsExpanded: Bool = false
    @State private var stockExpanded: Bool = false
    @State private var repeatingExpanded: Bool = false

    var body: some View {
        NavigationSplitView {
            List(selection: $router.selection) {
                ForEach(visibleSections) { section in
                    switch section {
                    case .products:
                        productsDisclosure
                    case .stock:
                        stockDisclosure
                    case .repeatingTasks:
                        repeatingDisclosure
                    default:
                        Label(L(section.titleKey, lang),
                              systemImage: section.systemImage)
                            .tag(SidebarSelection.section(section))
                    }
                }
            }
            .navigationTitle(L("app.title", lang))
            .safeAreaInset(edge: .bottom) {
                sidebarFooter
            }
        } detail: {
            NavigationStack {
                detailContent
            }
            .id(router.selection)
        }
        .id(lang.current)
        .task {
            ensureValidSelection()
        }
        .onChange(of: session.isLoggedIn) { _, _ in
            ensureValidSelection()
        }
    }

    /// Picks a sensible default sidebar entry if the current selection is
    /// nil or not visible for the logged-in user's role. Admins keep their
    /// historical default (Checklists). Non-admins land on Repeating Tasks
    /// — the only work surface they have.
    private func ensureValidSelection() {
        let visible = visibleSections
        if let current = router.selection, isSelectionVisible(current, in: visible) {
            return
        }
        let admin = session.currentUser(in: viewContext)?.isAdmin ?? false
        let target: SidebarSection = admin ? .checklists : (visible.first ?? .settings)
        router.selection = .section(target)
    }

    private func isSelectionVisible(_ sel: SidebarSelection,
                                     in visible: [SidebarSection]) -> Bool {
        switch sel {
        case .section(let s):
            return visible.contains(s)
        case .productsVendor:
            return visible.contains(.products)
        case .stockVendor:
            return visible.contains(.stock)
        case .repeatingList:
            return visible.contains(.repeatingTasks)
        }
    }

    private var visibleSections: [SidebarSection] {
        SidebarSection.visible(
            forAdmin: session.currentUser(in: viewContext)?.isAdmin ?? false)
    }

    private func sidebarLabel(_ section: SidebarSection) -> some View {
        Label {
            Text(L(section.titleKey, lang))
        } icon: {
            Image(systemName: section.systemImage)
        }
    }

    /// A sidebar parent that is both selectable and expandable.
    ///
    /// macOS keeps the native `DisclosureGroup`: its triangle is a hit target
    /// of its own, so the label row still selects. On iPadOS the label row
    /// *is* the toggle — touching it only expands the node, which left the
    /// parent's own list (every vendor at once) unreachable by touch. There
    /// the row is assembled by hand: the label carries the selection tag, a
    /// chevron button does the expanding, and the children follow as indented
    /// sibling rows.
    @ViewBuilder
    private func sidebarParent<Children: View>(
        _ section: SidebarSection,
        isExpanded: Binding<Bool>,
        hasChildren: Bool,
        @ViewBuilder children: @escaping () -> Children
    ) -> some View {
#if os(macOS)
        DisclosureGroup(isExpanded: isExpanded) {
            children()
        } label: {
            sidebarLabel(section)
                .tag(SidebarSelection.section(section))
        }
#else
        HStack(spacing: 0) {
            sidebarLabel(section)
            Spacer(minLength: 8)
            if hasChildren {
                Button {
                    withAnimation { isExpanded.wrappedValue.toggle() }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                        .frame(width: 44, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(L(isExpanded.wrappedValue
                                      ? "sidebar.collapse" : "sidebar.expand", lang))
            }
        }
        .tag(SidebarSelection.section(section))

        if isExpanded.wrappedValue {
            children()
                .padding(.leading, 20)
        }
#endif
    }

    @ViewBuilder
    private var productsDisclosure: some View {
        sidebarParent(.products,
                      isExpanded: $productsExpanded,
                      hasChildren: !allVendors.isEmpty) {
            ForEach(allVendors, id: \.objectID) { vendor in
                Label {
                    Text(vendor.displayLabel)
                } icon: {
                    Image(systemName: "building.2.crop.circle")
                }
                .tag(SidebarSelection.productsVendor(vendor.objectID))
            }
        }
    }

    @ViewBuilder
    private var stockDisclosure: some View {
        sidebarParent(.stock,
                      isExpanded: $stockExpanded,
                      hasChildren: !vendorsWithStock.isEmpty) {
            ForEach(vendorsWithStock, id: \.objectID) { vendor in
                Label {
                    Text(vendor.displayLabel)
                } icon: {
                    Image(systemName: "building.2.crop.circle")
                }
                .tag(SidebarSelection.stockVendor(vendor.objectID))
            }
        }
    }

    /// Bottom-anchored sidebar footer: shows the signed-in user (with an
    /// admin badge) and a one-tap logout. Tapping Logout clears the
    /// session; `AppEntryView` then routes back to the login screen
    /// automatically because its body branches on `session.isLoggedIn`.
    @ViewBuilder
    private var sidebarFooter: some View {
        if let user = session.currentUser(in: viewContext) {
            HStack(spacing: 8) {
                Image(systemName: "person.crop.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(user.displayName ?? "")
                        .font(.callout)
                        .lineLimit(1)
                    if user.isAdmin {
                        Text(L("users.admin", lang))
                            .font(.caption2)
                            .foregroundStyle(.tint)
                    }
                }
                Spacer()
                Button {
                    session.logout()
                } label: {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.body)
                }
                .buttonStyle(.borderless)
                .help(L("auth.logout", lang))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }

    @ViewBuilder
    private var repeatingDisclosure: some View {
        sidebarParent(.repeatingTasks,
                      isExpanded: $repeatingExpanded,
                      hasChildren: !repeatingLists.isEmpty) {
            ForEach(repeatingLists, id: \.objectID) { list in
                Label {
                    Text(list.name ?? "")
                } icon: {
                    Image(systemName: list.isActive
                          ? "arrow.triangle.2.circlepath"
                          : "pause.circle")
                }
                .tag(SidebarSelection.repeatingList(list.objectID))
            }
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch router.selection {
        case .section(let section):
            switch section {
            case .templates:     TemplateListView()
            case .itemTemplates: ItemTemplateListView()
            case .labels:        LabelListView()
            case .users:         UserListView()
            case .vendors:       VendorListView()
            case .products:      ProductListView()
            case .scan:          ProductScanView()
            case .orders:        OrderListView()
            case .stock:         ProductListView(inStockOnly: true)
            case .wishlist:      WishlistView()
            case .checklists:    ChecklistListView()
            case .repeatingTasks: RepeatingTasksOverviewView()
            case .history:       HistoryView()
            case .settings:      SettingsView()
            }
        case .repeatingList(let id):
            if let list = try? viewContext.existingObject(with: id) as? RepeatingTaskList {
                RepeatingTaskListDetailView(list: list)
            } else {
                ContentUnavailableView(
                    L("placeholder.selectSection", lang),
                    systemImage: "arrow.triangle.2.circlepath"
                )
            }
        case .productsVendor(let id):
            if let vendor = try? viewContext.existingObject(with: id) as? Vendor {
                ProductListView(vendor: vendor)
            } else {
                ContentUnavailableView(
                    L("placeholder.selectSection", lang),
                    systemImage: "shippingbox"
                )
            }
        case .stockVendor(let id):
            if let vendor = try? viewContext.existingObject(with: id) as? Vendor {
                ProductListView(vendor: vendor, inStockOnly: true)
            } else {
                ContentUnavailableView(
                    L("placeholder.selectSection", lang),
                    systemImage: "archivebox"
                )
            }
        case .none:
            ContentUnavailableView(
                L("placeholder.selectSection", lang),
                systemImage: "sidebar.left"
            )
        }
    }
}

#Preview {
    RootView()
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(LanguageManager())
        .environmentObject(AppRouter())
}
