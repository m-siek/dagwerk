//
//  Vendor+DisplayLabel.swift
//  Checklists
//

import Foundation

extension Vendor {
    /// What the UI should show for this vendor. Prefers the user-edited
    /// `displayName` (a short label), falling back to `companyName` if no
    /// override is set. Trims whitespace.
    ///
    /// Use this everywhere a vendor is rendered for the user. The only
    /// place that should still surface `companyName` directly is the
    /// vendor editor's "Firmenname" field, where the full legal name is
    /// the source of truth.
    var displayLabel: String {
        if let dn = displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !dn.isEmpty {
            return dn
        }
        return (companyName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
