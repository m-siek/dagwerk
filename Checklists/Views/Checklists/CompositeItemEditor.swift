//
//  CompositeItemEditor.swift
//  Checklists
//

import SwiftUI
import CoreData

/// Local UI state for one composite-item field. The parent view owns a
/// `[UUID: FieldValue]` dictionary keyed by field ID and binds individual
/// rows through the helpers on `CompositeItemEditor`.
struct CompositeFieldValue: Equatable {
    var text: String = ""
    var date: Date = Date()
    var dateActive: Bool = false
    var toggle: Bool? = nil
}

/// Editor body + persistence helpers for a multi-field `ChecklistItem`
/// (`kind == .composite`). Stateless View — the parent passes a binding to
/// the value dictionary and drives Save/Clear through the static helpers
/// `hydrate(from:)`, `apply(values:to:)`, and `clear(item:)`.
struct CompositeItemEditor: View {
    @EnvironmentObject private var lang: LanguageManager
    @ObservedObject var item: ChecklistItem
    @Binding var values: [UUID: CompositeFieldValue]
    @Binding var hasAnswer: Bool
    /// When true (read-only), text-kind sub-fields render as selectable
    /// `Text` instead of a `TextField` so macOS users can copy values
    /// out of a done / non-process-able checklist. Defaults to false
    /// (editable) for backwards compatibility with existing call sites.
    var isReadOnly: Bool = false

    var body: some View {
        ForEach(sortedFields, id: \.objectID) { field in
            Section(header: header(for: field)) {
                fieldEditor(for: field)
            }
        }
    }

    private var sortedFields: [ChecklistItemField] {
        let set = (item.fields as? Set<ChecklistItemField>) ?? []
        return set.sorted { $0.order < $1.order }
    }

    @ViewBuilder
    private func header(for field: ChecklistItemField) -> some View {
        let label = field.label?.isEmpty == false
            ? (field.label ?? "")
            : L("itemTemplates.field.label", lang)
        Text(label)
    }

    @ViewBuilder
    private func fieldEditor(for field: ChecklistItemField) -> some View {
        let id = field.id ?? UUID()
        let kind = CheckKind(raw: field.kind)
        switch kind {
        case .text:
            if isReadOnly {
                let raw = values[id]?.text ?? ""
                // Plain Text + textSelection deliberately not wrapped in
                // a .disabled() — macOS disables text selection on
                // disabled subtrees. The parent passes isReadOnly here
                // and refrains from applying .disabled to keep this
                // selectable.
                Text(raw.isEmpty ? "—" : raw)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(L("item.answer.textPlaceholder", lang),
                          text: textBinding(for: id),
                          axis: .vertical)
                    .lineLimit(5, reservesSpace: true)
            }
        case .date:
            VStack(alignment: .leading, spacing: 8) {
                Toggle(L("vendors.vendorSince.set", lang),
                       isOn: dateActiveBinding(for: id))
                    .disabled(isReadOnly)
                if values[id]?.dateActive ?? false {
                    DatePicker(L("item.answer.datePlaceholder", lang),
                               selection: dateBinding(for: id),
                               displayedComponents: [.date])
                        .disabled(isReadOnly)
                }
            }
        case .toggle:
            Picker(L("item.answered", lang),
                   selection: toggleBinding(for: id)) {
                Text(L("item.answer.pass", lang)).tag(Bool?.some(true))
                Text(L("item.answer.fail", lang)).tag(Bool?.some(false))
                Text(L("item.answer.unanswered", lang)).tag(Bool?.none)
            }
            #if os(iOS)
            .pickerStyle(.segmented)
            #endif
            .disabled(isReadOnly)
        case .composite, .unknown:
            Text(L("kind.unknown", lang))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Bindings keyed off the parent's value dictionary

    private func textBinding(for id: UUID) -> Binding<String> {
        Binding(
            get: { values[id]?.text ?? "" },
            set: { newValue in
                var v = values[id] ?? CompositeFieldValue()
                v.text = newValue
                values[id] = v
                hasAnswer = true
            }
        )
    }

    private func dateBinding(for id: UUID) -> Binding<Date> {
        Binding(
            get: { values[id]?.date ?? Date() },
            set: { newValue in
                var v = values[id] ?? CompositeFieldValue()
                v.date = newValue
                v.dateActive = true
                values[id] = v
                hasAnswer = true
            }
        )
    }

    private func dateActiveBinding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { values[id]?.dateActive ?? false },
            set: { newValue in
                var v = values[id] ?? CompositeFieldValue()
                v.dateActive = newValue
                values[id] = v
                hasAnswer = true
            }
        )
    }

    private func toggleBinding(for id: UUID) -> Binding<Bool?> {
        Binding(
            get: { values[id]?.toggle },
            set: { newValue in
                var v = values[id] ?? CompositeFieldValue()
                v.toggle = newValue
                values[id] = v
                hasAnswer = true
            }
        )
    }

    // MARK: - Static helpers driven by the parent

    /// Reads the persisted field values into a fresh dictionary the editor
    /// can render. We use `textValue == "set"` as the marker for an answered
    /// toggle so we can distinguish "user picked 'fail'" from "unanswered".
    static func hydrate(from item: ChecklistItem) -> [UUID: CompositeFieldValue] {
        var map: [UUID: CompositeFieldValue] = [:]
        let fields = (item.fields as? Set<ChecklistItemField>) ?? []
        for field in fields {
            guard let id = field.id else { continue }
            var v = CompositeFieldValue()
            switch CheckKind(raw: field.kind) {
            case .text:
                v.text = field.textValue ?? ""
            case .date:
                if let d = field.dateValue {
                    v.date = d
                    v.dateActive = true
                }
            case .toggle:
                if field.textValue == "set" {
                    v.toggle = field.boolValue
                }
            case .composite, .unknown:
                break
            }
            map[id] = v
        }
        return map
    }

    /// Writes the value dictionary back to the persisted `ChecklistItemField`
    /// rows. Empty fields stay empty (partial save is allowed).
    static func apply(values: [UUID: CompositeFieldValue], to item: ChecklistItem) {
        let fields = (item.fields as? Set<ChecklistItemField>) ?? []
        for field in fields {
            guard let id = field.id else { continue }
            let v = values[id] ?? CompositeFieldValue()
            switch CheckKind(raw: field.kind) {
            case .text:
                let trimmed = v.text.trimmingCharacters(in: .whitespacesAndNewlines)
                field.textValue = trimmed.isEmpty ? nil : trimmed
                field.dateValue = nil
                field.boolValue = false
            case .date:
                field.dateValue = v.dateActive ? v.date : nil
                field.textValue = nil
                field.boolValue = false
            case .toggle:
                if let answer = v.toggle {
                    field.boolValue = answer
                    field.textValue = "set"
                } else {
                    field.boolValue = false
                    field.textValue = nil
                }
                field.dateValue = nil
            case .composite, .unknown:
                break
            }
        }
    }

    /// Clears every persisted field's stored value back to unanswered.
    static func clear(item: ChecklistItem) {
        let fields = (item.fields as? Set<ChecklistItemField>) ?? []
        for field in fields {
            field.textValue = nil
            field.dateValue = nil
            field.boolValue = false
        }
    }

    /// Number of fields with a non-empty value, used by the summary row.
    static func filledFieldCount(_ item: ChecklistItem) -> Int {
        let fields = (item.fields as? Set<ChecklistItemField>) ?? []
        return fields.reduce(0) { acc, field in
            switch CheckKind(raw: field.kind) {
            case .text:   return acc + ((field.textValue ?? "").trimmingCharacters(in: .whitespaces).isEmpty ? 0 : 1)
            case .date:   return acc + (field.dateValue != nil ? 1 : 0)
            case .toggle: return acc + (field.textValue == "set" ? 1 : 0)
            case .composite, .unknown: return acc
            }
        }
    }
}
