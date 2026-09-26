//
//  VendorListView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct VendorListView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    @FetchRequest(
        sortDescriptors: [
            NSSortDescriptor(keyPath: \Vendor.companyName, ascending: true)
        ],
        animation: .default)
    private var vendors: FetchedResults<Vendor>

    @State private var editingVendor: Vendor?
    @State private var showingNew = false

    var body: some View {
        Group {
            if vendors.isEmpty {
                ContentUnavailableView(L("vendors.empty", lang),
                                       systemImage: "building.2")
            } else {
                List {
                    ForEach(vendors) { vendor in
                        HStack {
                            Button {
                                editingVendor = vendor
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(vendor.displayLabel)
                                            .font(.headline)
                                            .foregroundStyle(vendor.isActive ? .primary : .secondary)
                                        if let nr = vendor.externalNumber, !nr.isEmpty {
                                            Text("#\(nr)")
                                                .font(.caption.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                        if let since = vendor.vendorSince {
                                            Text("\(L("vendors.vendorSince", lang)): \(since.formatted(date: .abbreviated, time: .omitted))")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if !vendor.isActive {
                                        Text(L("vendors.inactive", lang))
                                            .font(.caption.bold())
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(.secondary.opacity(0.15), in: Capsule())
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            if isAdmin {
                                DeleteRowButton(
                                    confirmTitle: L("vendors.delete.confirm", lang)
                                ) { viewContext.deleteAndSave(vendor) }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(L("vendors.title", lang))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingNew = true
                } label: {
                    Label(L("vendors.new", lang), systemImage: "plus")
                }
                .help(L("vendors.new", lang))
            }
        }
        .sheet(isPresented: $showingNew) {
            NavigationStack {
                VendorEditorView(mode: .create)
            }
        }
        .sheet(item: $editingVendor) { vendor in
            NavigationStack {
                VendorEditorView(mode: .edit(vendor))
            }
        }
    }

    private var isAdmin: Bool {
        session.currentUser(in: viewContext)?.isAdmin ?? false
    }
}

#Preview {
    NavigationStack { VendorListView() }
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(LanguageManager())
        .environmentObject(Session())
}
