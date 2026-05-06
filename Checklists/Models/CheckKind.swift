//
//  CheckKind.swift
//  Checklists
//

import Foundation

enum CheckKind: String, CaseIterable, Identifiable, Hashable {
    case toggle
    case text
    case date
    case composite
    case unknown

    init(raw: String?) {
        self = CheckKind(rawValue: raw ?? "") ?? .unknown
    }

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .toggle:    "kind.toggle"
        case .text:      "kind.text"
        case .date:      "kind.date"
        case .composite: "kind.composite"
        case .unknown:   "kind.unknown"
        }
    }

    var systemImage: String {
        switch self {
        case .toggle:    "checkmark.circle"
        case .text:      "text.alignleft"
        case .date:      "calendar"
        case .composite: "rectangle.stack"
        case .unknown:   "questionmark.circle"
        }
    }

    /// Kinds that can be picked when authoring a `Template` or `ItemTemplate`
    /// field. Composite is excluded — it is only set by the ad-hoc factory.
    static var selectableCases: [CheckKind] { [.toggle, .text, .date] }
}
