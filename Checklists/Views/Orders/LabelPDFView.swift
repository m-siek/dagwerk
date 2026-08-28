//
//  LabelPDFView.swift
//  Checklists
//

import SwiftUI
import CoreData

/// One A4 portrait page containing up to 3 product labels (12 × 8 cm each)
/// stacked in a single column. PLU-dominant layout: huge PLU on the
/// left, designation top-right, computed unit price bottom-right.
/// Small free-space block carries ingredients + per-batch traceability.
struct LabelPDFView: View {
    let order: Order
    let lines: [OrderLine]
    let lang: LanguageManager

    static let pageSize = CGSize(width: 595, height: 842)         // A4 portrait, 72 dpi
    static let labelSize = CGSize(width: 340.16, height: 226.77)  // 12 × 8 cm
    static let labelsPerPage = 3

    var body: some View {
        VStack(spacing: 24) {
            ForEach(Array(lines.enumerated()), id: \.element.objectID) { _, line in
                LabelCard(order: order, line: line, lang: lang)
                    .frame(width: Self.labelSize.width,
                           height: Self.labelSize.height)
            }
            Spacer(minLength: 0)
        }
        .frame(width: Self.pageSize.width,
               height: Self.pageSize.height,
               alignment: .top)
        .padding(.top, 40)
        .background(Color.white)
        .foregroundStyle(Color.black)
    }
}

// MARK: - Single label

private struct LabelCard: View {
    let order: Order
    @ObservedObject var line: OrderLine
    let lang: LanguageManager

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            pluColumn
                .frame(width: 135)
            rightColumn
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .padding(12)
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .stroke(Color.black, lineWidth: 0.5)
        )
    }

    // MARK: PLU (huge, vertically centred)

    private var pluColumn: some View {
        VStack {
            Spacer(minLength: 0)
            Text(line.plu?.isEmpty == false ? (line.plu ?? "") : "—")
                .font(.custom("Georgia", size: 84))
                .minimumScaleFactor(0.4)
                .lineLimit(1)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            Spacer(minLength: 0)
        }
    }

    // MARK: Right column (designation top, ingredients, details, price bottom)

    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(line.productDesignation ?? "")
                .font(.custom("Georgia-Bold", size: 17))
                .lineLimit(3)
                .multilineTextAlignment(.leading)

            if !effectiveIngredients.isEmpty {
                Text(effectiveIngredients)
                    .font(.custom("Georgia", size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }

            Spacer(minLength: 0)

            if !allergensLine.isEmpty {
                Text(allergensLine)
                    .font(.custom("Georgia-Bold", size: 10))
                    .lineLimit(2)
            }

            if !detailsLine.isEmpty {
                Text(detailsLine)
                    .font(.custom("Georgia", size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Text(priceText)
                .font(.custom("Georgia", size: 22))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.leading, 6)
    }

    // MARK: Allergens (own line, prominent)

    private var allergensLine: String {
        let value = line.allergens?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !value.isEmpty else { return "" }
        return "\(L("orders.labels.column.allergens", lang)): \(value)"
    }

    // MARK: Details row (MHD · LOT · Origin · Bio-Zert.)

    private var detailsLine: String {
        var parts: [String] = []
        if let mhd = effectiveBestBefore {
            let label = L("orders.labels.column.mhd", lang)
            parts.append("\(label) \(mhd.formatted(date: .numeric, time: .omitted))")
        }
        if !effectiveLot.isEmpty {
            let label = L("orders.labels.column.lot", lang)
            parts.append("\(label) \(effectiveLot)")
        }
        if let origin = line.originCountry, !origin.isEmpty {
            let label = L("orders.labels.column.origin", lang)
            parts.append("\(label) \(origin)")
        }
        // EU-organic classification ("EU-Landwirtschaft" etc.) is
        // self-descriptive — append it without a label prefix.
        if let originClass = line.originClassification, !originClass.isEmpty {
            parts.append(originClass)
        }
        if !bioCert.isEmpty {
            let label = L("orders.labels.column.bioCert", lang)
            parts.append("\(label) \(bioCert)")
        }
        return parts.joined(separator: " · ")
    }

    private var bioCert: String {
        if let s = order.vendor?.bioCertificateNumber, !s.isEmpty { return s }
        return line.product?.vendor?.bioCertificateNumber ?? ""
    }

    // MARK: Effective ingredients / MHD / LOT with checklist + product fallback
    //
    // Resolution chain (per user request):
    //   1. OrderLine snapshot — frozen at order creation.
    //   2. From the linked checklist:
    //      • Preferred: a composite ChecklistItem (kind=.composite) linked
    //        to this product whose sub-fields (ChecklistItemField) carry
    //        named values like "MHD", "LOT", "Inhaltsstoffe". This is the
    //        common path when items are added via "Add ad-hoc product".
    //      • Fallback: a top-level ChecklistItem whose itemDescription
    //        looks like the target (kind=.date for MHD, kind=.text for
    //        the others) and value is non-empty.
    //   3. The live base Product (whatever's on the product record now).

    private static let mhdNeedles = ["mhd", "haltbar", "best before", "bestbefore", "mindesthaltbarkeit"]
    private static let lotNeedles = ["lot", "charge", "chargen"]
    private static let ingredientsNeedles = ["inhaltsstoffe", "inhalt", "ingredient", "zutaten"]

    private var effectiveIngredients: String {
        if let v = line.ingredients, !v.isEmpty { return v }
        if let v = textFromChecklist(matching: Self.ingredientsNeedles), !v.isEmpty { return v }
        return line.product?.ingredients ?? ""
    }

    private var effectiveBestBefore: Date? {
        if let v = line.bestBefore { return v }
        if let v = dateFromChecklist(matching: Self.mhdNeedles) { return v }
        return line.product?.bestBefore
    }

    private var effectiveLot: String {
        if let v = line.lotCode, !v.isEmpty { return v }
        if let v = textFromChecklist(matching: Self.lotNeedles), !v.isEmpty { return v }
        return line.product?.lotCode ?? ""
    }

    private func dateFromChecklist(matching needles: [String]) -> Date? {
        for item in checklistItemsForThisProduct() {
            // Composite: scan sub-fields by label
            if item.kind == CheckKind.composite.rawValue,
               let fields = item.fields as? Set<ChecklistItemField> {
                for field in fields
                    where Self.labelMatches(field.label, needles)
                       && field.kind == CheckKind.date.rawValue {
                    if let d = field.dateValue { return d }
                }
            }
            // Non-composite: top-level date item with matching description
            if item.kind == CheckKind.date.rawValue,
               Self.labelMatches(item.itemDescription, needles),
               let d = item.dateValue {
                return d
            }
        }
        return nil
    }

    private func textFromChecklist(matching needles: [String]) -> String? {
        for item in checklistItemsForThisProduct() {
            // Composite: scan sub-fields by label
            if item.kind == CheckKind.composite.rawValue,
               let fields = item.fields as? Set<ChecklistItemField> {
                for field in fields
                    where Self.labelMatches(field.label, needles)
                       && field.kind == CheckKind.text.rawValue {
                    if let v = field.textValue, !v.isEmpty { return v }
                }
            }
            // Non-composite: top-level text item with matching description
            if item.kind == CheckKind.text.rawValue,
               Self.labelMatches(item.itemDescription, needles),
               let v = item.textValue, !v.isEmpty {
                return v
            }
        }
        return nil
    }

    private func checklistItemsForThisProduct() -> [ChecklistItem] {
        guard let product = line.product,
              let order = line.parentOrder,
              let checklists = order.checklists as? Set<Checklist> else {
            return []
        }
        var out: [ChecklistItem] = []
        for checklist in checklists {
            guard let items = checklist.items as? Set<ChecklistItem> else { continue }
            for item in items where item.product?.objectID == product.objectID {
                out.append(item)
            }
        }
        return out
    }

    private static func labelMatches(_ label: String?, _ needles: [String]) -> Bool {
        guard let raw = label?.lowercased(), !raw.isEmpty else { return false }
        return needles.contains { raw.contains($0) }
    }

    // MARK: Price formula
    //
    // Convert measure to grams using the `unit` field:
    //   "g" / "gramm" / ""  → measure × 1
    //   "kg" / "kilo" / "kilogramm" → measure × 1000
    //   anything else (Liter, Stk, …) → no per-unit calc, raw price
    //
    // Then: perKg = price ÷ measureGrams × 1000
    //   perKg < 30 €/kg  → render as "<X.XX> €/ kg"
    //   otherwise        → render as "<X.XX> €/ 100 g"
    //
    // Price source: salesPrice when > 0, else listPrice.
    // Without measureGrams or price the raw price (or "—") is shown.

    private var priceText: String {
        guard let product = line.product else { return "—" }
        let basePrice: Double = {
            if product.salesPrice > 0 { return product.salesPrice }
            if product.listPrice > 0 { return product.listPrice }
            return 0
        }()

        guard basePrice > 0 else { return "—" }

        let measureGrams = measureInGrams(product)
        guard measureGrams > 0 else {
            return basePrice.formatted(.currency(code: "EUR").precision(.fractionLength(2)))
        }

        let perKg = basePrice / measureGrams * 1000
        if perKg < 30 {
            return formatNumber(perKg) + " €/ kg"
        } else {
            let per100g = basePrice / measureGrams * 100
            return formatNumber(per100g) + " €/ 100 g"
        }
    }

    private func measureInGrams(_ product: Product) -> Double {
        let raw = (product.measure ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard let value = Double(raw), value > 0 else { return 0 }
        let unit = (product.unit ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch unit {
        case "kg", "kilo", "kilogramm", "kilogramme":
            return value * 1000
        case "", "g", "gr", "gramm", "gramme":
            return value
        default:
            return 0  // unknown unit; signal "no per-unit calculation"
        }
    }

    private func formatNumber(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2)))
    }
}
