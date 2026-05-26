//
//  RootView.swift
//  Checklists
//

import SwiftUI
import CoreData

enum SidebarSection: Hashable, Identifiable, CaseIterable {
    case users, templates, itemTemplates, vendors, products, orders, stock, checklists, repeatingTasks, history, settings
    var id: Self { self }

    var titleKey: String {
        switch self {
        case .users:          "sidebar.users"
        case .templates:      "sidebar.templates"
        case .itemTemplates:  "sidebar.itemTemplates"
        case .vendors:        "sidebar.vendors"
        case .products:       "sidebar.products"
        case .orders:         "sidebar.orders"
        case .stock:          "sidebar.stock"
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
        case .vendors:        "building.2"
        case .products:       "shippingbox"
        case .orders:         "cart"
        case .stock:          "archivebox"
        case .checklists:     "checklist"
        case .repeatingTasks: "arrow.triangle.2.circlepath"
        case .history:        "clock.arrow.circlepath"
        case .settings:       "gear"
        }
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

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \Vendor.companyName, ascending: true)],
        predicate: NSPredicate(format: "products.@count > 0"),
        animation: .default)
    private var vendorsWithProducts: FetchedResults<Vendor>

    @FetchRequest(
        sortDescriptors: [
            NSSortDescriptor(key: "vendor.companyName", ascending: true),
            NSSortDescriptor(keyPath: \Product.designation, ascending: true)
        ],
        predicate: NSPredicate(format: "orderLines.@count > 0"),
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

    @State private var selection: SidebarSelection? = .section(.checklists)
    @State private var productsExpanded: Bool = false
    @State private var stockExpanded: Bool = false
    @State private var repeatingExpanded: Bool = false

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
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
        } detail: {
            NavigationStack {
                detailContent
            }
            .id(selection)
        }
        .id(lang.current)
    }

    private var visibleSections: [SidebarSection] {
        let isAdmin = session.currentUser(in: viewContext)?.isAdmin ?? false
        return SidebarSection.allCases.filter { section in
            switch section {
            case .users: return isAdmin
            default:     return true
            }
        }
    }

    @ViewBuilder
    private var productsDisclosure: some View {
        DisclosureGroup(
            isExpanded: $productsExpanded,
            content: {
                ForEach(vendorsWithProducts, id: \.objectID) { vendor in
                    Label {
                        Text(vendor.displayLabel)
                    } icon: {
                        Image(systemName: "building.2.crop.circle")
                    }
                    .tag(SidebarSelection.productsVendor(vendor.objectID))
                }
            },
            label: {
                Label {
                    Text(L(SidebarSection.products.titleKey, lang))
                } icon: {
                    Image(systemName: SidebarSection.products.systemImage)
                }
                .tag(SidebarSelection.section(.products))
            }
        )
    }

    @ViewBuilder
    private var stockDisclosure: some View {
        DisclosureGroup(
            isExpanded: $stockExpanded,
            content: {
                ForEach(vendorsWithStock, id: \.objectID) { vendor in
                    Label {
                        Text(vendor.displayLabel)
                    } icon: {
                        Image(systemName: "building.2.crop.circle")
                    }
                    .tag(SidebarSelection.stockVendor(vendor.objectID))
                }
            },
            label: {
                Label {
                    Text(L(SidebarSection.stock.titleKey, lang))
                } icon: {
                    Image(systemName: SidebarSection.stock.systemImage)
                }
                .tag(SidebarSelection.section(.stock))
            }
        )
    }

    @ViewBuilder
    private var repeatingDisclosure: some View {
        DisclosureGroup(
            isExpanded: $repeatingExpanded,
            content: {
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
            },
            label: {
                Label {
                    Text(L(SidebarSection.repeatingTasks.titleKey, lang))
                } icon: {
                    Image(systemName: SidebarSection.repeatingTasks.systemImage)
                }
                .tag(SidebarSelection.section(.repeatingTasks))
            }
        )
    }

    @ViewBuilder
    private var detailContent: some View {
        switch selection {
        case .section(let section):
            switch section {
            case .templates:     TemplateListView()
            case .itemTemplates: ItemTemplateListView()
            case .users:         UserListView()
            case .vendors:       VendorListView()
            case .products:      ProductListView()
            case .orders:        OrderListView()
            case .stock:         ProductListView(inStockOnly: true)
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
}
