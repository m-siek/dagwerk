//
//  ChecklistItemEditorView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct ChecklistItemEditorView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    @ObservedObject var item: ChecklistItem

    @State private var boolValue: Bool = false
    @State private var textValue: String = ""
    @State private var dateValue: Date = Date()
    @State private var commentValue: String = ""
    @State private var hasAnswer: Bool = false
    @State private var showingDeleteConfirm = false

    @State private var compositeValues: [UUID: CompositeFieldValue] = [:]
    @State private var didHydrate: Bool = false
    @State private var imagePreview: ScanImagePreview?

    var body: some View {
        let kind = CheckKind(raw: item.kind)

        Form {
            // For a product item the title is the product name, so the
            // description (the specific check) still adds context; for an
            // action item the title already IS the description — skip it.
            if let desc = item.itemDescription, !desc.isEmpty, desc != dialogTitle {
                Section {
                    Text(desc)
                        .font(.headline)
                }
            }

            if kind == .composite {
                // No outer .disabled() — that would suppress text
                // selection on macOS even on the read-only Text views.
                // CompositeItemEditor disables its own input controls
                // internally based on isReadOnly.
                CompositeItemEditor(item: item,
                                    values: $compositeValues,
                                    hasAnswer: $hasAnswer,
                                    isReadOnly: !isEditable)
            } else {
                Section {
                    singleFieldEditor(for: kind)
                        .disabled(!isEditable)
                }
            }

            Section(L("item.comment", lang)) {
                if isCommentEditable {
                    TextField(L("item.commentPlaceholder", lang),
                              text: $commentValue, axis: .vertical)
                        .lineLimit(4, reservesSpace: true)
                } else {
                    Text(commentValue.isEmpty ? "—" : commentValue)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            scansSection

            if hasAnswer, isEditable {
                Section {
                    Button(role: .destructive) {
                        clearAnswer(kind: kind)
                    } label: {
                        Label(L("item.clear", lang), systemImage: "arrow.uturn.backward")
                    }
                    .help(L("item.clear", lang))
                }
            }
        }
        .formStyle(.grouped)
        .textSelection(.enabled)
        .navigationTitle(dialogTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L((isEditable || isCommentEditable) ? "common.cancel" : "common.done", lang)) {
                    dismiss()
                }
            }
            if isEditable {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("common.save", lang)) { save(kind: kind) }
                        .disabled(!canSave(kind: kind))
                }
            } else if isCommentEditable {
                // Decisions are locked once done, but the comment can still
                // be added or amended without re-stamping the resolution.
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("common.save", lang)) { saveCommentOnly() }
                        .disabled(!commentChanged)
                }
            }
            if canDelete {
                ToolbarItem(placement: .destructiveAction) {
                    Button(role: .destructive) {
                        showingDeleteConfirm = true
                    } label: {
                        Label(L("common.delete", lang), systemImage: "trash")
                    }
                    .help(L("common.delete", lang))
                }
            }
        }
        .confirmationDialog(L("checklists.item.delete.confirm", lang),
                            isPresented: $showingDeleteConfirm,
                            titleVisibility: .visible) {
            Button(L("common.delete", lang), role: .destructive) {
                deleteItem()
            }
            Button(L("common.cancel", lang), role: .cancel) {
                showingDeleteConfirm = false
            }
        }
        .sheet(item: $imagePreview) { preview in
            NavigationStack {
                ScrollView([.horizontal, .vertical]) {
                    ScanImageView(data: preview.data)
                }
                .navigationTitle(L("scan.image.title", lang))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L("common.done", lang)) { imagePreview = nil }
                    }
                }
            }
            .frame(minWidth: 400, minHeight: 400)
        }
        .onAppear { hydrate(kind: kind) }
    }

    @ViewBuilder
    private var scansSection: some View {
        let scans = ((item.scans as? Set<PackageScan>) ?? [])
            .sorted { ($0.capturedAt ?? .distantPast) > ($1.capturedAt ?? .distantPast) }
        if !scans.isEmpty {
            Section(L("scan.section", lang)) {
                ForEach(scans, id: \.objectID) { scan in
                    ScanSummaryRow(scan: scan) { data in
                        imagePreview = ScanImagePreview(data: data)
                    }
                }
            }
        }
    }

    /// Dialog title: the product name when the item is tied to a product,
    /// otherwise the action name (its description).
    private var dialogTitle: String {
        if let name = item.product?.designation?.trimmingCharacters(in: .whitespaces),
           !name.isEmpty {
            return name
        }
        let desc = (item.itemDescription ?? "").trimmingCharacters(in: .whitespaces)
        return desc.isEmpty ? L("item.description", lang) : desc
    }

    /// Admins can delete an item only when the checklist is open AND the
    /// processing-eligibility rule is satisfied (no responsible assigned,
    /// or the current user *is* the responsible — even admins can't
    /// delete items inside a checklist assigned to someone else).
    private var canDelete: Bool {
        guard session.currentUser(in: viewContext)?.isAdmin == true else { return false }
        guard !(item.checklist?.isDone ?? true) else { return false }
        return canProcess
    }

    /// When `checklist.responsible` is set, only that user can edit /
    /// mark done / delete. Admin status doesn't override.
    private var canProcess: Bool {
        guard let responsible = item.checklist?.responsible else { return true }
        guard let current = session.currentUser(in: viewContext) else { return false }
        return current.objectID == responsible.objectID
    }

    /// True when the user is allowed to modify the item. False when the
    /// parent checklist is done (immutable history) OR a different
    /// responsible is assigned. The editor opens in either case so the
    /// user can view + copy content; inputs are just disabled.
    private var isEditable: Bool {
        guard !(item.checklist?.isDone ?? true) else { return false }
        return canProcess
    }

    /// The comment stays editable even after the checklist is done —
    /// decisions are frozen history, notes are not. Still respects the
    /// responsible gate (a checklist assigned to someone else is read-only).
    private var isCommentEditable: Bool {
        canProcess
    }

    private var commentChanged: Bool {
        let current = (item.comment ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return commentValue.trimmingCharacters(in: .whitespacesAndNewlines) != current
    }

    private func deleteItem() {
        let checklist = item.checklist
        viewContext.delete(item)
        checklist?.updatedAt = Date()
        do {
            try viewContext.save()
            dismiss()
        } catch {
            viewContext.rollback()
        }
    }

    @ViewBuilder
    private func singleFieldEditor(for kind: CheckKind) -> some View {
        switch kind {
        case .toggle:
            Picker(L("item.answered", lang),
                   selection: Binding(
                        get: { hasAnswer ? boolValue : nil },
                        set: { newValue in
                            if let v = newValue {
                                boolValue = v
                                hasAnswer = true
                            } else {
                                hasAnswer = false
                            }
                        })) {
                Text(L("item.answer.pass", lang)).tag(Bool?.some(true))
                Text(L("item.answer.fail", lang)).tag(Bool?.some(false))
                Text(L("item.answer.unanswered", lang)).tag(Bool?.none)
            }
            #if os(iOS)
            .pickerStyle(.segmented)
            #endif
        case .text:
            if isEditable {
                TextField(L("item.answer.textPlaceholder", lang),
                          text: $textValue, axis: .vertical)
                    .lineLimit(5, reservesSpace: true)
                    .onChange(of: textValue) { _, newValue in
                        hasAnswer = !newValue.trimmingCharacters(in: .whitespaces).isEmpty
                    }
            } else {
                Text(textValue.isEmpty ? "—" : textValue)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .date:
            TypableDateField(title: L("item.answer.datePlaceholder", lang),
                             date: $dateValue) {
                hasAnswer = true
            }
        case .composite, .unknown:
            Text(L("kind.unknown", lang))
                .foregroundStyle(.secondary)
        }
    }

    private func canSave(kind: CheckKind) -> Bool {
        // Composite items resolve regardless of which fields are filled —
        // partial save is allowed by design.
        if kind == .composite { return true }
        return hasAnswer
    }

    private func hydrate(kind: CheckKind) {
        guard !didHydrate else { return }
        didHydrate = true
        boolValue = item.boolValue
        textValue = item.textValue ?? ""
        dateValue = item.dateValue ?? Date()
        commentValue = item.comment ?? ""
        hasAnswer = item.resolvedAt != nil
        if kind == .composite {
            compositeValues = CompositeItemEditor.hydrate(from: item)
        }
    }

    private func save(kind: CheckKind) {
        let now = Date()
        switch kind {
        case .toggle:
            item.boolValue = boolValue
            item.textValue = nil
            item.dateValue = nil
        case .text:
            item.textValue = textValue.trimmingCharacters(in: .whitespacesAndNewlines)
            item.boolValue = false
            item.dateValue = nil
        case .date:
            item.dateValue = dateValue
            item.textValue = nil
            item.boolValue = false
        case .composite:
            CompositeItemEditor.apply(values: compositeValues, to: item)
        case .unknown:
            return
        }
        let trimmedComment = commentValue.trimmingCharacters(in: .whitespacesAndNewlines)
        item.comment = trimmedComment.isEmpty ? nil : trimmedComment
        item.resolvedAt = now
        item.checklist?.updatedAt = now

        // Capture any LOT entered on this item into the article's LOT history.
        if kind == .composite {
            ProductLotRecorder.recordFromFields(of: item, in: viewContext)
        }

        // Auto-resolve the parent checklist if every item is now done.
        if let checklist = item.checklist,
           !checklist.isDone,
           ChecklistDoneEvaluator.allResolved(checklist) {
            checklist.isDone = true
            checklist.completedAt = now
        }

        do {
            try viewContext.save()
            dismiss()
        } catch {
            viewContext.rollback()
        }
    }

    /// Persists only the comment, leaving the decision, `resolvedAt`, and
    /// the parent checklist's done state untouched. Used after completion.
    private func saveCommentOnly() {
        let trimmed = commentValue.trimmingCharacters(in: .whitespacesAndNewlines)
        item.comment = trimmed.isEmpty ? nil : trimmed
        item.checklist?.updatedAt = Date()
        do {
            try viewContext.save()
            dismiss()
        } catch {
            viewContext.rollback()
        }
    }

    private func clearAnswer(kind: CheckKind) {
        item.resolvedAt = nil
        item.boolValue = false
        item.textValue = nil
        item.dateValue = nil
        item.comment = nil
        if kind == .composite {
            CompositeItemEditor.clear(item: item)
            compositeValues.removeAll()
        }
        item.checklist?.updatedAt = Date()
        hasAnswer = false
        try? viewContext.save()
        dismiss()
    }
}

/// Identifiable wrapper so a scan's image data can drive a `.sheet(item:)`.
struct ScanImagePreview: Identifiable {
    let id = UUID()
    let data: Data
}

/// Read-only summary of one stored package scan: captured time, extracted
/// batch/origin values, an optional tappable image thumbnail, and the full
/// OCR text on demand.
private struct ScanSummaryRow: View {
    @EnvironmentObject private var lang: LanguageManager
    @ObservedObject var scan: PackageScan
    var onTapImage: (Data) -> Void

    @State private var showText = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "camera")
                    .foregroundStyle(.secondary)
                if let when = scan.capturedAt {
                    Text(when.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let data = scan.imageData {
                    Button {
                        onTapImage(data)
                    } label: {
                        ScanImageView(data: data)
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
            }
            if !metaLine.isEmpty {
                Text(metaLine).font(.callout)
            }
            if let text = scan.fullText, !text.isEmpty {
                DisclosureGroup(L("scan.fullText", lang), isExpanded: $showText) {
                    Text(text)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.caption)
            }
        }
        .padding(.vertical, 2)
    }

    private var metaLine: String {
        var parts: [String] = []
        if let lot = scan.lotCode, !lot.isEmpty {
            parts.append("\(L("orders.labels.column.lot", lang)) \(lot)")
        }
        if let mhd = scan.bestBefore {
            parts.append("\(L("orders.labels.column.mhd", lang)) \(mhd.formatted(date: .abbreviated, time: .omitted))")
        }
        if let country = scan.originCountry, !country.isEmpty {
            parts.append("\(L("orders.labels.column.origin", lang)) \(country)")
        }
        if let cls = scan.originClassification, !cls.isEmpty {
            parts.append(cls)
        }
        return parts.joined(separator: " · ")
    }
}
