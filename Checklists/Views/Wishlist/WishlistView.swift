//
//  WishlistView.swift
//  Checklists
//

import SwiftUI
import CoreData

/// What customers have asked us to stock or change. Staff write a wish down at
/// the counter and add a vote each time someone else asks for the same thing;
/// an admin closes it once it is stocked or finally turned down.
///
/// `Table` renders only its first column in a compact horizontal size class, so
/// the iPhone gets a stacked list driven by the same sort order instead.
struct WishlistView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \WishlistRequest.createdAt,
                                           ascending: false)],
        animation: .default)
    private var requests: FetchedResults<WishlistRequest>

    @State private var selection: WishlistRowID?
    @State private var sortOrder = [KeyPathComparator(\WishlistRow.votes, order: .reverse)]
    /// Non-nil while the blank row at the top of the list is being typed into.
    @State private var draftTopic: String?
    @State private var closing: WishlistRequest?
    @FocusState private var draftFocused: Bool

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var isCompact: Bool { horizontalSizeClass == .compact }
    #else
    private var isCompact: Bool { false }
    #endif

    var body: some View {
        VStack(spacing: 0) {
            actionBar
            Divider()
            content
        }
        .navigationTitle(L("wishlist.title", lang))
        .toolbar {
            if isCompact {
                ToolbarItem(placement: .secondaryAction) { sortMenu }
            }
        }
        .confirmationDialog(L("wishlist.close.title", lang),
                            isPresented: closingPresented,
                            titleVisibility: .visible) {
            Button(L("wishlist.close.fulfilled", lang)) { close(as: .fulfilled) }
            Button(L("wishlist.close.declined", lang), role: .destructive) {
                close(as: .declined)
            }
            Button(L("common.cancel", lang), role: .cancel) { closing = nil }
        } message: {
            Text(L("wishlist.close.message", lang))
        }
    }

    // MARK: - Actions

    private var actionBar: some View {
        HStack(spacing: 12) {
            Button(action: startDraft) {
                Label(L("wishlist.new", lang), systemImage: "plus")
            }
            .help(L("wishlist.new", lang))
            .disabled(draftTopic != nil)

            Button(action: vote) {
                Label(L("wishlist.vote", lang), systemImage: "hand.thumbsup")
            }
            .help(L("wishlist.vote", lang))
            .disabled(!canActOnSelection)

            if isAdmin {
                Button { closing = selectedRequest } label: {
                    Label(L("wishlist.close", lang), systemImage: "checkmark.circle")
                }
                .help(L("wishlist.close", lang))
                .disabled(!canActOnSelection)
            }
            Spacer()
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var content: some View {
        if rows.isEmpty {
            ContentUnavailableView(L("wishlist.empty", lang),
                                   systemImage: "list.star")
        } else if isCompact {
            compactList
        } else {
            table
        }
    }

    // MARK: - Regular width

    private var table: some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn(L("wishlist.topic", lang), value: \.topic) { row in
                topicCell(row)
            }
            .width(min: 200, ideal: 360)

            TableColumn(L("wishlist.firstRequest", lang), value: \.firstRequested) { row in
                Text(row.isDraft ? "–" : row.firstLabel)
            }
            .width(min: 90, ideal: 120)

            TableColumn(L("wishlist.lastRequest", lang), value: \.lastRequested) { row in
                Text(row.isDraft ? "–" : row.lastLabel)
            }
            .width(min: 90, ideal: 120)

            TableColumn(L("wishlist.votes", lang), value: \.votes) { row in
                Text(row.isDraft ? "–" : "\(row.votes)").monospacedDigit()
            }
            .width(min: 56, ideal: 72)

            TableColumn(L("wishlist.status", lang), value: \.statusLabel) { row in
                Text(row.isDraft ? "–" : row.statusLabel)
                    .foregroundStyle(row.isOpen ? .primary : .secondary)
            }
            .width(min: 90, ideal: 120)
        }
    }

    // MARK: - Compact width

    private var compactList: some View {
        List(selection: $selection) {
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 4) {
                    topicCell(row)
                    if !row.isDraft {
                        HStack(spacing: 10) {
                            labelled(L("wishlist.votes", lang), "\(row.votes)")
                            labelled(L("wishlist.status", lang), row.statusLabel)
                        }
                        labelled(L("wishlist.firstRequest", lang), row.firstLabel)
                        labelled(L("wishlist.lastRequest", lang), row.lastLabel)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .tag(row.id)
            }
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker(L("wishlist.sortBy", lang), selection: sortSelection) {
                ForEach(WishlistSort.allCases) { sort in
                    Text(L(sort.titleKey, lang)).tag(sort)
                }
            }
            Divider()
            Toggle(L("wishlist.sortAscending", lang), isOn: ascending)
        } label: {
            Label(L("wishlist.sortBy", lang), systemImage: "arrow.up.arrow.down")
        }
        .help(L("wishlist.sortBy", lang))
    }

    private var sortSelection: Binding<WishlistSort> {
        Binding(
            get: { WishlistSort(keyPath: sortOrder.first?.keyPath) ?? .votes },
            set: { sortOrder = [$0.comparator(ascending: sortOrder.first?.order != .reverse)] }
        )
    }

    private var ascending: Binding<Bool> {
        Binding(
            get: { sortOrder.first?.order != .reverse },
            set: { isAscending in
                let sort = WishlistSort(keyPath: sortOrder.first?.keyPath) ?? .votes
                sortOrder = [sort.comparator(ascending: isAscending)]
            }
        )
    }

    // MARK: - Cells

    /// The blank row types straight into the list, as a new wish is usually
    /// taken down mid-conversation with the customer. Committing it is what
    /// creates the record, so abandoning it leaves nothing behind to clean up.
    @ViewBuilder
    private func topicCell(_ row: WishlistRow) -> some View {
        if row.isDraft {
            // Return commits on both platforms; Escape is macOS-only, and iOS
            // needs no equivalent because committing an empty topic discards
            // the draft rather than writing a blank wish.
            TextField(L("wishlist.topic.prompt", lang), text: draftBinding)
                .focused($draftFocused)
                .onSubmit(commitDraft)
                .textFieldStyle(.roundedBorder)
                #if os(macOS)
                .onExitCommand { draftTopic = nil }
                #endif
        } else {
            Text(row.topic)
        }
    }

    @ViewBuilder
    private func labelled(_ title: String, _ value: String) -> some View {
        Text("\(title): \(value)")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    // MARK: - State

    private var isAdmin: Bool {
        session.currentUser(in: viewContext)?.isAdmin ?? false
    }

    private var selectedRequest: WishlistRequest? {
        guard case .saved(let id)? = selection else { return nil }
        return requests.first { $0.objectID == id }
    }

    /// Voting on, or closing, a request that is already settled would say a
    /// customer asked for something we have stopped tracking.
    private var canActOnSelection: Bool {
        selectedRequest?.status == .open
    }

    private var draftBinding: Binding<String> {
        Binding(get: { draftTopic ?? "" }, set: { draftTopic = $0 })
    }

    private var closingPresented: Binding<Bool> {
        Binding(get: { closing != nil }, set: { if !$0 { closing = nil } })
    }

    // MARK: - Mutations

    private func startDraft() {
        draftTopic = ""
        selection = .draft
        DispatchQueue.main.async { draftFocused = true }
    }

    private func commitDraft() {
        let topic = (draftTopic ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        draftTopic = nil
        guard !topic.isEmpty else { return }
        let request = WishlistRequest.make(topic: topic, in: viewContext)
        save()
        selection = .saved(request.objectID)
    }

    private func vote() {
        guard let request = selectedRequest, request.status == .open else { return }
        request.addVote()
        save()
    }

    private func close(as status: WishlistStatus) {
        guard let request = closing else { return }
        request.close(as: status)
        closing = nil
        save()
    }

    private func save() {
        do {
            try viewContext.save()
        } catch {
            viewContext.rollback()
        }
    }

    // MARK: - Rows

    /// The draft is pinned to the top rather than sorted, so it does not jump
    /// away from the cursor as the topic is typed.
    private var rows: [WishlistRow] {
        let formatter = DateFormatter()
        formatter.locale = lang.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .none

        let saved = requests.map { request in
            WishlistRow(
                id: .saved(request.objectID),
                topic: (request.topic ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                firstRequested: request.firstRequestedAt,
                lastRequested: request.lastRequestedAt,
                firstLabel: formatter.string(from: request.firstRequestedAt),
                lastLabel: formatter.string(from: request.lastRequestedAt),
                votes: request.voteCount,
                statusLabel: L(request.status.localizationKey, lang),
                isOpen: request.status == .open)
        }
        .sorted(using: sortOrder)

        guard let draftTopic else { return saved }
        let now = Date()
        return [WishlistRow(id: .draft,
                            topic: draftTopic,
                            firstRequested: now,
                            lastRequested: now,
                            firstLabel: "",
                            lastLabel: "",
                            votes: 0,
                            statusLabel: "",
                            isOpen: true)] + saved
    }
}

/// A row is either the unsaved draft at the top or a stored request; the draft
/// has no `NSManagedObjectID` to be identified by until it is committed.
enum WishlistRowID: Hashable {
    case draft
    case saved(NSManagedObjectID)
}

/// One row of the wishlist, flattened out of `WishlistRequest` so every
/// sortable column is a non-optional `Comparable` — `KeyPathComparator` cannot
/// sort a Core Data `String?` or `Date?`.
struct WishlistRow: Identifiable {
    let id: WishlistRowID
    let topic: String
    let firstRequested: Date
    let lastRequested: Date
    let firstLabel: String
    let lastLabel: String
    let votes: Int
    let statusLabel: String
    let isOpen: Bool

    var isDraft: Bool { id == .draft }
}

/// The sortable columns, for the compact-width sort menu. The table's own
/// header clicks write `sortOrder` directly; this maps a key path back to the
/// menu entry so both paths share one source of truth.
enum WishlistSort: String, CaseIterable, Identifiable {
    case topic, firstRequest, lastRequest, votes, status

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .topic:        "wishlist.topic"
        case .firstRequest: "wishlist.firstRequest"
        case .lastRequest:  "wishlist.lastRequest"
        case .votes:        "wishlist.votes"
        case .status:       "wishlist.status"
        }
    }

    var keyPath: PartialKeyPath<WishlistRow> {
        switch self {
        case .topic:        \WishlistRow.topic
        case .firstRequest: \WishlistRow.firstRequested
        case .lastRequest:  \WishlistRow.lastRequested
        case .votes:        \WishlistRow.votes
        case .status:       \WishlistRow.statusLabel
        }
    }

    init?(keyPath: PartialKeyPath<WishlistRow>?) {
        guard let match = Self.allCases.first(where: { $0.keyPath == keyPath }) else { return nil }
        self = match
    }

    func comparator(ascending: Bool) -> KeyPathComparator<WishlistRow> {
        let order: SortOrder = ascending ? .forward : .reverse
        switch self {
        case .topic:        return KeyPathComparator(\WishlistRow.topic, order: order)
        case .firstRequest: return KeyPathComparator(\WishlistRow.firstRequested, order: order)
        case .lastRequest:  return KeyPathComparator(\WishlistRow.lastRequested, order: order)
        case .votes:        return KeyPathComparator(\WishlistRow.votes, order: order)
        case .status:       return KeyPathComparator(\WishlistRow.statusLabel, order: order)
        }
    }
}

#Preview {
    NavigationStack { WishlistView() }
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(LanguageManager())
        .environmentObject(Session())
}
