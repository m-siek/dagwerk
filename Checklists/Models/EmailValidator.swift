//
//  EmailValidator.swift
//  Checklists
//

import Foundation

enum EmailValidator {

    static func isValid(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(where: { $0.isWhitespace }) else {
            return false
        }
        let parts = trimmed.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2,
              !parts[0].isEmpty,
              !parts[1].isEmpty,
              parts[1].contains(".") else {
            return false
        }
        let domain = parts[1]
        guard let lastDot = domain.lastIndex(of: "."),
              domain.distance(from: lastDot, to: domain.endIndex) > 1 else {
            return false
        }
        return true
    }
}
