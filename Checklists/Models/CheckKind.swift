//
//  CheckKind.swift
//  Checklists
//

import Foundation

enum CheckKind: String, CaseIterable, Identifiable, Hashable {
    case toggle
    case text
    case date
    case unknown

    init(raw: String?) {
        self = CheckKind(rawValue: raw ?? "") ?? .unknown
    }

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .toggle: "kind.toggle"
        case .text:   "kind.text"
        case .date:   "kind.date"
        case .unknown: "kind.unknown"
        }
    }

    var systemImage: String {
        switch self {
        case .toggle: "checkmark.circle"
        case .text:   "text.alignleft"
        case .date:   "calendar"
        case .unknown: "questionmark.circle"
        }
    }

    static var selectableCases: [CheckKind] { [.toggle, .text, .date] }
}
