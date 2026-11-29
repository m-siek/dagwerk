//
//  ProductFieldProposalRow.swift
//  Checklists
//

import SwiftUI

/// One "copy this field onto the product?" row, shared by the batch label-scan
/// sheet and the order/checklist scan review so both read identically.
///
/// A proposal that would replace an existing value shows the old value struck
/// through above the new one, and the new one in orange — overwriting is the
/// case worth hesitating over, so it has to look different from filling a gap.
struct ProductFieldProposalRow: View {
    @Binding var proposal: ProductFieldProposal
    @EnvironmentObject private var lang: LanguageManager

    var body: some View {
        Toggle(isOn: $proposal.isSelected) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L(proposal.field.localizationKey, lang))
                    .font(.callout)
                if proposal.overwrites {
                    Text(proposal.current)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .strikethrough()
                        .lineLimit(2)
                }
                Text(proposal.scanned)
                    .font(.caption)
                    .foregroundStyle(proposal.overwrites ? .orange : .secondary)
                    .lineLimit(3)
            }
        }
    }
}
