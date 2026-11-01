//
//  LabelDraft.swift
//  Checklists
//

import Foundation

/// Editable value-type mirror of a `LabelElement`, used by the canvas editor so
/// moves/resizes/formatting changes stay in SwiftUI state until the user saves
/// (matching the `DraftItem` pattern in `TemplateEditorView`). All geometry is
/// in millimetres.
struct DraftLabelElement: Identifiable {
    let id: UUID
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var fieldKey: String
    var customText: String
    var fontName: String
    var fontSize: Double
    var inset: Double
    var bold: Bool
    var italic: Bool
    var underline: Bool
    var alignment: LabelAlignment
    var textColorHex: String
    var borderWidth: Double
    var borderColorHex: String
    var backgroundColorHex: String

    init(id: UUID = UUID(),
         x: Double = 2,
         y: Double = 2,
         width: Double = 30,
         height: Double = 10,
         fieldKey: String = "",
         customText: String = "",
         fontName: String = "",
         fontSize: Double = 10,
         inset: Double = 1,
         bold: Bool = false,
         italic: Bool = false,
         underline: Bool = false,
         alignment: LabelAlignment = .leading,
         textColorHex: String = "#000000",
         borderWidth: Double = 0,
         borderColorHex: String = "#000000",
         backgroundColorHex: String = "") {
        self.id = id
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.fieldKey = fieldKey
        self.customText = customText
        self.fontName = fontName
        self.fontSize = fontSize
        self.inset = inset
        self.bold = bold
        self.italic = italic
        self.underline = underline
        self.alignment = alignment
        self.textColorHex = textColorHex
        self.borderWidth = borderWidth
        self.borderColorHex = borderColorHex
        self.backgroundColorHex = backgroundColorHex
    }

    init(source: LabelElement) {
        self.id = source.id ?? UUID()
        self.x = source.x
        self.y = source.y
        self.width = source.width
        self.height = source.height
        self.fieldKey = source.fieldKey ?? ""
        self.customText = source.customText ?? ""
        self.fontName = source.fontName ?? ""
        self.fontSize = source.fontSize
        self.inset = source.inset
        self.bold = source.bold
        self.italic = source.italic
        self.underline = source.underline
        self.alignment = LabelAlignment(raw: source.alignment)
        self.textColorHex = source.textColorHex ?? "#000000"
        self.borderWidth = source.borderWidth
        self.borderColorHex = source.borderColorHex ?? "#000000"
        self.backgroundColorHex = source.backgroundColorHex ?? ""
    }
}
