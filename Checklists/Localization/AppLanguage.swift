//
//  AppLanguage.swift
//  Checklists
//

import Foundation

enum AppLanguage: String, CaseIterable, Identifiable, Hashable {
    case german  = "de"
    case english = "en"

    var id: String { rawValue }

    var locale: Locale { Locale(identifier: rawValue) }

    /// Display name for the picker — always the *native* form so users can
    /// recognise their language regardless of the currently active UI locale.
    var nativeName: String {
        switch self {
        case .german:  "Deutsch"
        case .english: "English"
        }
    }
}
