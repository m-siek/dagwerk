//
//  LabelFormattingPanel.swift
//  Checklists
//

import SwiftUI

/// Formatting controls for the selected frame. Bound directly to the draft
/// element so edits preview live on the canvas. Shows a hint when nothing is
/// selected.
struct LabelFormattingPanel: View {
    @EnvironmentObject private var lang: LanguageManager
    @Binding var element: DraftLabelElement?
    let labelWidthMM: Double
    let labelHeightMM: Double

    private let fontFamilies = LabelDesign.fontFamilies()
    private let minSizeMM: Double = 4

    var body: some View {
        if let binding = Binding($element) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(L("labels.formatting", lang))
                        .font(.headline)

                    fieldRow(binding)
                    Divider()
                    geometryControls(binding)
                    Divider()
                    fontControls(binding)
                    styleControls(binding)
                    alignmentControl(binding)
                    Divider()
                    colorControls(binding)
                    borderControls(binding)
                }
                .padding(.vertical, 4)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "hand.tap")
                    .font(.title)
                    .foregroundStyle(.secondary)
                Text(L("labels.formatting.none", lang))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
        }
    }

    // MARK: - Field binding

    @ViewBuilder
    private func fieldRow(_ el: Binding<DraftLabelElement>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("labels.field", lang)).font(.caption).foregroundStyle(.secondary)
            HStack {
                if LabelDataSources.isFreeText(el.wrappedValue.fieldKey) {
                    Text(L("labels.freeText", lang)).fontWeight(.medium)
                    Spacer()
                    clearFieldButton(el)
                } else if let source = LabelDataSources.source(forKey: el.wrappedValue.fieldKey) {
                    Text(L(source.labelKey, lang)).fontWeight(.medium)
                    Spacer()
                    clearFieldButton(el)
                } else {
                    Text(L("labels.field.none", lang)).foregroundStyle(.secondary)
                    Spacer()
                }
            }

            if LabelDataSources.isFreeText(el.wrappedValue.fieldKey) {
                TextField(L("labels.text", lang), text: el.customText, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
            }
        }
    }

    private func clearFieldButton(_ el: Binding<DraftLabelElement>) -> some View {
        Button {
            el.wrappedValue.fieldKey = ""
        } label: {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .help(L("labels.field.clear", lang))
    }

    // MARK: - Geometry (precise size + position, in mm)

    @ViewBuilder
    private func geometryControls(_ el: Binding<DraftLabelElement>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("labels.frame.geometry", lang)).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                mmField(L("labels.frame.x", lang), el.x,
                        min: 0, max: labelWidthMM - el.wrappedValue.width)
                mmField(L("labels.frame.y", lang), el.y,
                        min: 0, max: labelHeightMM - el.wrappedValue.height)
            }
            HStack(spacing: 8) {
                mmField(L("labels.frame.width", lang), el.width,
                        min: minSizeMM, max: labelWidthMM - el.wrappedValue.x)
                mmField(L("labels.frame.height", lang), el.height,
                        min: minSizeMM, max: labelHeightMM - el.wrappedValue.y)
            }
        }
    }

    private func mmField(_ title: String, _ value: Binding<Double>, min lo: Double, max hi: Double) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
                .frame(width: 42, alignment: .leading)
            TextField("", value: value, format: .number.precision(.fractionLength(0...1)))
                .textFieldStyle(.roundedBorder)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .onChange(of: value.wrappedValue) { _, nv in
                    let clamped = Swift.max(lo, Swift.min(Swift.max(lo, hi), nv))
                    if clamped != nv { value.wrappedValue = clamped }
                }
        }
    }

    // MARK: - Font

    @ViewBuilder
    private func fontControls(_ el: Binding<DraftLabelElement>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("labels.font", lang)).font(.caption).foregroundStyle(.secondary)
            Picker(L("labels.font", lang), selection: el.fontName) {
                Text(L("labels.font.system", lang)).tag("")
                ForEach(fontFamilies, id: \.self) { family in
                    Text(family).tag(family)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }

        VStack(alignment: .leading, spacing: 4) {
            Text(L("labels.size", lang)).font(.caption).foregroundStyle(.secondary)
            Picker(L("labels.size", lang), selection: el.fontSize) {
                ForEach(LabelDesign.fontSizes, id: \.self) { size in
                    Text(String(format: "%g", size)).tag(size)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }

        Stepper(value: el.inset, in: 0...20, step: 0.5) {
            Text(String(format: L("labels.inset.value", lang), el.wrappedValue.inset))
                .font(.caption)
        }
    }

    // MARK: - Style

    @ViewBuilder
    private func styleControls(_ el: Binding<DraftLabelElement>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("labels.style", lang)).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                styleToggle(isOn: el.bold, systemImage: "bold", help: L("labels.style.bold", lang))
                styleToggle(isOn: el.italic, systemImage: "italic", help: L("labels.style.italic", lang))
                styleToggle(isOn: el.underline, systemImage: "underline", help: L("labels.style.underline", lang))
            }
        }
    }

    private func styleToggle(isOn: Binding<Bool>, systemImage: String, help: String) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Image(systemName: systemImage)
                .frame(width: 30, height: 26)
                .background(isOn.wrappedValue ? Color.accentColor.opacity(0.25) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.secondary.opacity(0.4)))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Alignment

    @ViewBuilder
    private func alignmentControl(_ el: Binding<DraftLabelElement>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("labels.alignment", lang)).font(.caption).foregroundStyle(.secondary)
            Picker(L("labels.alignment", lang), selection: el.alignment) {
                ForEach(LabelAlignment.allCases) { a in
                    Image(systemName: a.systemImage).tag(a)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    // MARK: - Colors

    @ViewBuilder
    private func colorControls(_ el: Binding<DraftLabelElement>) -> some View {
        ColorPicker(L("labels.textColor", lang), selection: hexColorBinding(el.textColorHex, fallback: "#000000"))
            .font(.caption)

        VStack(alignment: .leading, spacing: 4) {
            Toggle(L("labels.background", lang), isOn: backgroundEnabled(el))
                .font(.caption)
            if !el.wrappedValue.backgroundColorHex.isEmpty {
                ColorPicker(L("labels.background.color", lang),
                            selection: hexColorBinding(el.backgroundColorHex, fallback: "#FFFFFF"))
                    .font(.caption)
            }
        }
    }

    // MARK: - Border

    @ViewBuilder
    private func borderControls(_ el: Binding<DraftLabelElement>) -> some View {
        Stepper(value: el.borderWidth, in: 0...10, step: 0.25) {
            Text(String(format: L("labels.border.value", lang), el.wrappedValue.borderWidth))
                .font(.caption)
        }
        if el.wrappedValue.borderWidth > 0 {
            ColorPicker(L("labels.border.color", lang),
                        selection: hexColorBinding(el.borderColorHex, fallback: "#000000"))
                .font(.caption)
        }
    }

    // MARK: - Hex <-> Color bindings

    private func hexColorBinding(_ hex: Binding<String>, fallback: String) -> Binding<Color> {
        Binding(
            get: { Color(labelHex: hex.wrappedValue) ?? Color(labelHex: fallback) ?? .black },
            set: { hex.wrappedValue = $0.labelHexString() }
        )
    }

    private func backgroundEnabled(_ el: Binding<DraftLabelElement>) -> Binding<Bool> {
        Binding(
            get: { !el.wrappedValue.backgroundColorHex.isEmpty },
            set: { el.wrappedValue.backgroundColorHex = $0 ? "#FFFFFF" : "" }
        )
    }
}
