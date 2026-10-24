//
//  DevEnvironmentBanner.swift
//  Checklists
//

import SwiftUI

/// A persistent warning strip shown whenever the app is talking to the CloudKit
/// **Development** database (Xcode / local dev builds) rather than Production
/// (TestFlight / App Store). Development and Production data are separate, so
/// this prevents the "where did my data go?" trap.
struct DevEnvironmentBanner: View {
    @EnvironmentObject private var lang: LanguageManager

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(L("env.development.banner", lang))
                .font(.caption.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .padding(.horizontal, 10)
        .background(Color.orange)
    }
}
