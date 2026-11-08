//
//  StartOrderFlow.swift
//  Checklists
//

import SwiftUI
import CoreData

/// Which order action the vendor-first flow leads into. (Import is vendor-
/// agnostic now — see `ImportOrderAutoDetectSheet` — so only create is here.)
enum StartOrderMode: Identifiable {
    case create
    var id: Int { 0 }
}

/// Two-step wrapper launched from the Orders view: first pick a vendor, then
/// drop into the vendor-scoped create sheet. The target sheet brings its own
/// `NavigationStack` and dismiss, so this shows either the vendor picker or the
/// target — never both — avoiding nested navigation.
struct StartOrderFlow: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var router: AppRouter

    let mode: StartOrderMode
    @State private var vendor: Vendor?

    var body: some View {
        if let vendor {
            switch mode {
            case .create:
                CreateOrderSheet(vendor: vendor) { _ in dismiss() }
                    .environmentObject(lang)
            }
        } else {
            SelectVendorView { vendor = $0 }
                .environmentObject(lang)
        }
    }
}

/// A dropdown of active vendors. Calls `onSelect` as soon as one is chosen.
struct SelectVendorView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \Vendor.companyName, ascending: true)],
        predicate: NSPredicate(format: "isActive == YES"),
        animation: .default)
    private var vendors: FetchedResults<Vendor>

    @State private var selected: Vendor?
    let onSelect: (Vendor) -> Void

    var body: some View {
        NavigationStack {
            Form {
                if vendors.isEmpty {
                    ContentUnavailableView(L("vendors.empty", lang),
                                           systemImage: "building.2")
                } else {
                    Picker(L("orders.selectVendor", lang), selection: $selected) {
                        Text(verbatim: "—").tag(Vendor?.none)
                        ForEach(vendors, id: \.objectID) { vendor in
                            Text(vendor.displayLabel).tag(Vendor?.some(vendor))
                        }
                    }
                    #if os(macOS)
                    .pickerStyle(.menu)
                    #endif
                    .onChange(of: selected) { _, newValue in
                        if let newValue { onSelect(newValue) }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(L("orders.selectVendor", lang))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.cancel", lang)) { dismiss() }
                }
            }
        }
    }
}
