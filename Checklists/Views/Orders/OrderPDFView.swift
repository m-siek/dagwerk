//
//  OrderPDFView.swift
//  Checklists
//

import SwiftUI
import CoreData

/// SwiftUI layout used both as the source for `OrderPDFRenderer` (to
/// produce a PDF) and as the in-sheet preview. Sized to A4 portrait
/// (595 × 842 pt at 72 dpi). Single page; line lists that exceed the
/// page will clip.
struct OrderPDFView: View {
    @ObservedObject var order: Order
    let signer: String
    let lang: LanguageManager

    static let pageSize = CGSize(width: 595, height: 842)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Spacer().frame(height: 36)
            vendorBlock
            Spacer().frame(height: 32)
            greetingBlock
            Spacer().frame(height: 24)
            lineTable
            Spacer(minLength: 0)
            signoffBlock
        }
        .padding(48)
        .frame(width: Self.pageSize.width,
               height: Self.pageSize.height,
               alignment: .topLeading)
        .background(Color.white)
        .foregroundStyle(Color.black)
    }

    // MARK: - Sections

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(CompanyInfo.name).font(.body.bold())
                Text(CompanyInfo.streetAddress).font(.body)
                Text("\(CompanyInfo.zipCode) \(CompanyInfo.city)").font(.body)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 8) {
                Image("VollgutLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 140, maxHeight: 56)
                if let createdAt = order.createdAt {
                    Text(createdAt.formatted(date: .abbreviated, time: .omitted))
                        .font(.body)
                }
            }
        }
    }

    private var vendorBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(vendorLines, id: \.self) { line in
                Text(line).font(.body)
            }
        }
    }

    private var vendorLines: [String] {
        var lines: [String] = []
        if let v = order.vendor {
            let label = v.displayLabel
            lines.append(label.isEmpty ? "—" : label)
            if let street = v.streetAddress, !street.isEmpty {
                lines.append(street)
            }
            let zip = v.zipCode ?? ""
            let city = v.city ?? ""
            let cityLine = [zip, city]
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if !cityLine.isEmpty {
                lines.append(cityLine)
            }
        } else {
            lines.append("—")
        }
        return lines
    }

    private var greetingBlock: some View {
        Text(L("orders.pdf.greeting", lang))
            .font(.body)
            .lineSpacing(4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var lineTable: some View {
        let lines = sortedLines
        return VStack(alignment: .leading, spacing: 0) {
            tableHeader
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.06))
            if lines.isEmpty {
                HStack { Text("—"); Spacer() }
                    .padding(.vertical, 6)
            } else {
                ForEach(Array(lines.enumerated()), id: \.element.objectID) { _, line in
                    lineRow(line)
                        .padding(.vertical, 4)
                    Divider()
                }
            }
        }
        .font(.callout)
    }

    private var tableHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(L("orders.pdf.column.article", lang))
                .frame(width: 110, alignment: .leading)
            Text(L("orders.pdf.column.designation", lang))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(L("orders.pdf.column.amount", lang))
                .frame(width: 80, alignment: .trailing)
        }
        .font(.callout.bold())
        .padding(.horizontal, 4)
    }

    private func lineRow(_ line: OrderLine) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(line.articleNumber ?? "")
                .font(.callout.monospacedDigit())
                .frame(width: 110, alignment: .leading)
            Text(line.productDesignation ?? "")
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(line.amount.formatted(.number.precision(.fractionLength(0...3))))
                .font(.callout.monospacedDigit())
                .frame(width: 80, alignment: .trailing)
        }
        .padding(.horizontal, 4)
    }

    private var signoffBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("orders.pdf.signoff", lang))
            Text(signer.isEmpty ? "—" : signer).font(.body.bold())
        }
        .font(.body)
        .padding(.top, 24)
    }

    private var sortedLines: [OrderLine] {
        let set = (order.lines as? Set<OrderLine>) ?? []
        return set.sorted { $0.sortOrder < $1.sortOrder }
    }
}
