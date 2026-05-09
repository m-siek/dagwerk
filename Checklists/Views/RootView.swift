//
//  RootView.swift
//  Checklists
//

import SwiftUI
import CoreData

enum SidebarSection: Hashable, Identifiable, CaseIterable {
    case users, templates, itemTemplates, vendors, products, orders, checklists, history, settings
    var id: Self { self }

    var titleKey: String {
        switch self {
        case .users:         "sidebar.users"
        case .templates:     "sidebar.templates"
        case .itemTemplates: "sidebar.itemTemplates"
        case .vendors:       "sidebar.vendors"
        case .products:      "sidebar.products"
        case .orders:        "sidebar.orders"
        case .checklists:    "sidebar.checklists"
        case .history:       "sidebar.history"
        case .settings:      "sidebar.settings"
        }
    }

    var systemImage: String {
        switch self {
        case .users:         "person.2"
        case .templates:     "doc.on.doc"
        case .itemTemplates: "rectangle.stack"
        case .vendors:       "building.2"
        case .products:      "shippingbox"
        case .orders:        "cart"
        case .checklists:    "checklist"
        case .history:       "clock.arrow.circlepath"
        case .settings:      "gear"
        }
    }
}

/// Sidebar selection. The Products node has a flat top-level entry plus
/// per-vendor children, so a single `SidebarSection?` isn't enough.
enum SidebarSelection: Hashable {
    case section(SidebarSection)
    case productsVendor(NSManagedObjectID)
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

    @State private var selection: SidebarSelection? = .section(.checklists)
    @State private var productsExpanded: Bool = false

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(visibleSections) { section in
                    if section == .products {
                        productsDisclosure
                    } else {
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
            case .checklists:    ChecklistListView()
            case .history:       HistoryView()
            case .settings:      SettingsView()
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
