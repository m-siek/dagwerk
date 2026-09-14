//
//  TypableDateField.swift
//  Checklists
//

import SwiftUI

/// A date input that offers the graphical date picker AND free typing
/// (`dd.MM.yyyy`), for contexts where entering a known date by keyboard is
/// faster than spinning a wheel (notably iOS, where the plain `DatePicker`
/// isn't typable). The picker and the text field stay in sync; an invalid
/// typed value reverts to the last good date on commit.
struct TypableDateField: View {
    let title: String
    @Binding var date: Date
    /// Called whenever the value is changed through either control.
    var onChange: (() -> Void)? = nil

    @EnvironmentObject private var lang: LanguageManager
    @State private var text: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            DatePicker(title, selection: $date, displayedComponents: [.date])
                .onChange(of: date) { _, _ in
                    if !focused { text = Self.format(date) }
                    onChange?()
                }
            TextField(L("date.typedHint", lang), text: $text)
                .font(.callout.monospaced())
                #if os(iOS)
                .keyboardType(.numbersAndPunctuation)
                .autocorrectionDisabled()
                #endif
                .focused($focused)
                .onSubmit(commitText)
                .onChange(of: focused) { _, isFocused in
                    if !isFocused { commitText() }
                }
        }
        .onAppear { text = Self.format(date) }
    }

    private func commitText() {
        if let parsed = Self.parse(text) {
            date = parsed
            text = Self.format(parsed)   // normalize (e.g. 1.3.26 -> 01.03.2026)
            onChange?()
        } else {
            text = Self.format(date)     // revert to the last valid date
        }
    }

    private static func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = pattern
        return f
    }

    private static func format(_ date: Date) -> String {
        formatter("dd.MM.yyyy").string(from: date)
    }

    private static func parse(_ s: String) -> Date? {
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        for pattern in ["dd.MM.yyyy", "d.M.yyyy", "dd.MM.yy", "d.M.yy"] {
            if let d = formatter(pattern).date(from: trimmed) { return d }
        }
        return nil
    }
}
