//
//  LanguageManager.swift
//  Checklists
//

import Foundation
import SwiftUI
import Combine

@MainActor
final class LanguageManager: ObservableObject {

    static let storageKey = "appLanguage"

    @Published var current: AppLanguage {
        didSet { persist(current) }
    }

    init() {
        let stored = UserDefaults.standard.string(forKey: Self.storageKey)
        self.current = AppLanguage(rawValue: stored ?? "") ?? .german
        // Reflect the choice into AppleLanguages so out-of-process
        // surfaces (system alerts, share sheets) follow on next launch.
        Self.writeAppleLanguages(current)
    }

    var locale: Locale { current.locale }

    /// Bundle for the currently selected `.lproj`. Falls back to the main
    /// bundle when the lproj can't be located (e.g. catalog not yet built).
    var bundle: Bundle {
        if let path = Bundle.main.path(forResource: current.rawValue, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle
        }
        return .main
    }

    func set(_ language: AppLanguage) {
        guard language != current else { return }
        current = language
    }

    private func persist(_ language: AppLanguage) {
        UserDefaults.standard.set(language.rawValue, forKey: Self.storageKey)
        Self.writeAppleLanguages(language)
    }

    private static func writeAppleLanguages(_ language: AppLanguage) {
        UserDefaults.standard.set([language.rawValue], forKey: "AppleLanguages")
    }
}

/// Looks up a string in the bundle picked by `LanguageManager`. Use this
/// instead of bare `Text("key")` so runtime language switches actually flip
/// the rendered string without an app restart.
@MainActor
func L(_ key: String, _ manager: LanguageManager) -> String {
    NSLocalizedString(key, tableName: nil, bundle: manager.bundle, value: key, comment: "")
}
