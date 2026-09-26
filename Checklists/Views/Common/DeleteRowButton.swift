//
//  DeleteRowButton.swift
//  Checklists
//

import SwiftUI
import CoreData

/// Inline, always-visible delete affordance for a list row — identical on
/// macOS and iOS (no swipe, no context menu). Renders a trailing trash (or
/// custom) button and always confirms before running `action`.
///
/// Gating is the caller's job: only place this in a row the current user may
/// delete (e.g. wrap in `if isAdmin`). Kept borderless so it captures its own
/// taps and doesn't trigger the row's navigation / selection.
struct DeleteRowButton: View {
    @EnvironmentObject private var lang: LanguageManager

    let confirmTitle: String
    var message: String?
    var actionLabel: String?
    var systemImage: String = "trash"
    let action: () -> Void

    @State private var confirming = false

    var body: some View {
        Button(role: .destructive) {
            confirming = true
        } label: {
            Image(systemName: systemImage)
                .foregroundStyle(.red)
        }
        .buttonStyle(.borderless)
        .help(actionLabel ?? L("common.delete", lang))
        .confirmationDialog(confirmTitle,
                            isPresented: $confirming,
                            titleVisibility: .visible) {
            Button(actionLabel ?? L("common.delete", lang),
                   role: .destructive,
                   action: action)
            Button(L("common.cancel", lang), role: .cancel) { }
        } message: {
            if let message { Text(message) }
        }
    }
}

extension NSManagedObjectContext {
    /// Deletes the object and persists, rolling back on failure. The single
    /// path list-row delete buttons use, replacing the ad-hoc
    /// `delete` + `try? save()` duplicated across views.
    func deleteAndSave(_ object: NSManagedObject) {
        delete(object)
        do {
            try save()
        } catch {
            rollback()
        }
    }
}
