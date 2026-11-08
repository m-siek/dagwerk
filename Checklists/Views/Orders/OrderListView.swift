//
//  OrderListView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct OrderListView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var router: AppRouter

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \Order.createdAt, ascending: false)],
        animation: .default)
    private var orders: FetchedResults<Order>

    @State private var startMode: StartOrderMode?
    @State private var showingImport = false

    var body: some View {
        Group {
            if orders.isEmpty {
                ContentUnavailableView(L("orders.empty", lang),
                                       systemImage: "cart")
            } else {
                List {
                    ForEach(orders) { order in
                        HStack {
                            NavigationLink(value: order) {
                                OrderRow(order: order)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            if isAdmin {
                                DeleteRowButton(
                                    confirmTitle: L("orders.delete.confirm", lang),
                                    actionLabel: L("orders.delete", lang)
                                ) { viewContext.deleteAndSave(order) }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(L("orders.title", lang))
        .navigationDestination(for: Order.self) { order in
            OrderDetailView(order: order)
        }
        .toolbar {
            if isAdmin {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        startMode = .create
                    } label: {
                        Label(L("orders.create", lang), systemImage: "cart.badge.plus")
                    }
                    .help(L("orders.create", lang))
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingImport = true
                    } label: {
                        Label(L("orders.import", lang), systemImage: "doc.badge.arrow.up.fill")
                    }
                    .help(L("orders.import.help", lang))
                }
            }
        }
        .sheet(item: $startMode) { mode in
            StartOrderFlow(mode: mode)
                .environmentObject(lang)
                .environmentObject(router)
                .environment(\.managedObjectContext, viewContext)
        }
        .sheet(isPresented: $showingImport) {
            ImportOrderAutoDetectSheet()
                .environmentObject(lang)
                .environmentObject(router)
                .environment(\.managedObjectContext, viewContext)
        }
    }

    private var isAdmin: Bool {
        session.currentUser(in: viewContext)?.isAdmin ?? false
    }
}

private struct OrderRow: View {
    @EnvironmentObject private var lang: LanguageManager
    @ObservedObject var order: Order

    var body: some View {
        let lineCount = (order.lines as? Set<OrderLine>)?.count ?? 0
        let checklistCount = (order.checklists as? Set<Checklist>)?.count ?? 0
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(order.vendor?.displayLabel ?? "—")
                    .font(.headline)
                if order.isSent {
                    Image(systemName: "paperplane.fill")
                        .font(.caption)
                        .foregroundStyle(.tint)
                }
                if checklistCount > 0 {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }
            HStack(spacing: 10) {
                if let createdAt = order.createdAt {
                    Text(createdAt.formatted(date: .abbreviated, time: .shortened))
                }
                Text(String(format: L("orders.lineCount", lang), lineCount))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if let fileName = order.importFileName, !fileName.isEmpty {
                Label(fileName, systemImage: "doc")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}

#Preview {
    NavigationStack { OrderListView() }
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(LanguageManager())
        .environmentObject(AppRouter())
}
