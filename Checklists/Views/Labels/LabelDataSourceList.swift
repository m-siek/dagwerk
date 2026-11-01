//
//  LabelDataSourceList.swift
//  Checklists
//

import SwiftUI

/// The draggable list of product data sources. Each row can be dragged onto a
/// frame in the canvas to bind that field; the payload is the source `key`.
struct LabelDataSourceList: View {
    @EnvironmentObject private var lang: LanguageManager
    let usedKeys: Set<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("labels.dataSources", lang))
                .font(.headline)
            Text(L("labels.dataSources.hint", lang))
                .font(.caption)
                .foregroundStyle(.secondary)

            ScrollView {
                VStack(spacing: 4) {
                    row(title: L("labels.freeText", lang),
                        key: LabelDataSources.freeTextKey,
                        systemImage: "character.cursor.ibeam")
                        .draggable(LabelDataSources.freeTextKey)

                    Divider().padding(.vertical, 2)

                    ForEach(LabelDataSources.all) { source in
                        row(title: L(source.labelKey, lang),
                            key: source.key,
                            systemImage: "line.3.horizontal")
                            .draggable(source.key)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func row(title: String, key: String, systemImage: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(title)
                .lineLimit(1)
            Spacer()
            if usedKeys.contains(key) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
    }
}
