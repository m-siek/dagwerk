//
//  LabelEditorView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct LabelEditorView: View {
    enum Mode {
        case create
        case edit(LabelTemplate)
    }

    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    let mode: Mode

    @State private var name: String = ""
    @State private var widthMM: Double = LabelDesign.defaultWidthMM
    @State private var heightMM: Double = LabelDesign.defaultHeightMM
    @State private var elements: [DraftLabelElement] = []
    @State private var selectedIDs: Set<UUID> = []
    @State private var hydrated = false
    @State private var showingProductPicker = false
    @State private var pickedProduct: Product?
    @State private var testPDF: TestPDF?
    private let templateID: NSManagedObjectID?

    private struct TestPDF: Identifiable {
        let id = UUID()
        let data: Data
        let jobName: String
    }

    init(mode: Mode) {
        self.mode = mode
        switch mode {
        case .edit(let template): self.templateID = template.objectID
        case .create: self.templateID = nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            HStack(spacing: 0) {
                LabelCanvasView(elements: $elements,
                                selectedIDs: $selectedIDs,
                                widthMM: widthMM,
                                heightMM: heightMM)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider()

                rightColumn
                    .frame(width: 300)
                    .padding(12)
            }
        }
        #if os(macOS)
        .frame(minWidth: 920, minHeight: 600)
        #endif
        .navigationTitle(navigationTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("common.cancel", lang)) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(L("common.save", lang)) { save() }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .sheet(isPresented: $showingProductPicker) {
            NavigationStack {
                ProductPicker(vendor: nil, selection: $pickedProduct)
                    .navigationTitle(L("labels.test.pickProduct", lang))
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(L("common.cancel", lang)) { showingProductPicker = false }
                        }
                    }
            }
            .frame(minWidth: 480, minHeight: 520)
            .environmentObject(lang)
            .environment(\.managedObjectContext, viewContext)
        }
        .onChange(of: pickedProduct) { _, product in
            guard let product else { return }
            pickedProduct = nil
            if let data = LabelTemplatePDFRenderer.render(elements: elements,
                                                          widthMM: widthMM,
                                                          heightMM: heightMM,
                                                          product: product) {
                let title = name.trimmingCharacters(in: .whitespaces)
                testPDF = TestPDF(data: data, jobName: title.isEmpty ? L("labels.new", lang) : title)
            }
        }
        .sheet(item: $testPDF) { item in
            LabelPDFPreviewSheet(title: L("labels.test.title", lang),
                                 pdfData: item.data,
                                 jobName: item.jobName)
                .environmentObject(lang)
        }
        .onAppear(perform: hydrate)
    }

    // MARK: - Top bar (name + add frame + label size)

    private var topBar: some View {
        HStack(spacing: 16) {
            TextField(L("labels.name", lang), text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 280)

            Button {
                addFrame()
            } label: {
                Label(L("labels.addFrame", lang), systemImage: "plus.rectangle")
            }
            .help(L("labels.addFrame", lang))

            Button {
                showingProductPicker = true
            } label: {
                Label(L("labels.test", lang), systemImage: "printer")
            }
            .help(L("labels.test", lang))
            .disabled(elements.isEmpty)

            Spacer()

            HStack(spacing: 6) {
                Text(L("labels.size", lang)).foregroundStyle(.secondary)
                mmField($widthMM)
                Text("×").foregroundStyle(.secondary)
                mmField($heightMM)
                Text(L("labels.mm", lang)).foregroundStyle(.secondary)
            }
            .font(.callout)
        }
        .padding(12)
    }

    private func mmField(_ value: Binding<Double>) -> some View {
        TextField("", value: value, format: .number)
            .textFieldStyle(.roundedBorder)
            .frame(width: 56)
            #if os(iOS)
            .keyboardType(.decimalPad)
            #endif
            .onChange(of: value.wrappedValue) { _, newValue in
                if newValue < 10 { value.wrappedValue = 10 }
                if newValue > 500 { value.wrappedValue = 500 }
            }
    }

    // MARK: - Right column (data sources + formatting)

    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabelDataSourceList(usedKeys: usedKeys)
                .frame(maxHeight: .infinity)
            Divider()
            if selectedIDs.count > 1 {
                multiSelectionHint
                    .frame(maxHeight: .infinity)
            } else {
                LabelFormattingPanel(element: selectedBinding,
                                     labelWidthMM: widthMM,
                                     labelHeightMM: heightMM)
                    .frame(maxHeight: .infinity)
            }
        }
    }

    private var multiSelectionHint: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.on.square.dashed")
                .font(.title)
                .foregroundStyle(.secondary)
            Text(String(format: L("labels.multiSelected", lang), selectedIDs.count))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    private var usedKeys: Set<String> {
        Set(elements.map { $0.fieldKey }.filter { !$0.isEmpty })
    }

    /// A binding to the single selected element (or nil), writing through to the
    /// `elements` array so formatting edits preview live.
    private var selectedBinding: Binding<DraftLabelElement?> {
        Binding(
            get: {
                guard selectedIDs.count == 1, let id = selectedIDs.first else { return nil }
                return elements.first { $0.id == id }
            },
            set: { newValue in
                guard let newValue, let idx = elements.firstIndex(where: { $0.id == newValue.id }) else { return }
                elements[idx] = newValue
            }
        )
    }

    private var navigationTitle: String {
        switch mode {
        case .create: L("labels.new", lang)
        case .edit: L("common.edit", lang)
        }
    }

    // MARK: - Actions

    private func addFrame() {
        var element = DraftLabelElement()
        // Offset successive frames slightly so they don't stack exactly.
        let offset = Double(elements.count % 10) * 3
        element.x = min(max(2 + offset, 0), widthMM - element.width)
        element.y = min(max(2 + offset, 0), heightMM - element.height)
        elements.append(element)
        selectedIDs = [element.id]
    }

    private func hydrate() {
        guard !hydrated else { return }
        hydrated = true
        guard let id = templateID,
              let template = try? viewContext.existingObject(with: id) as? LabelTemplate else { return }
        name = template.name ?? ""
        widthMM = template.widthMM
        heightMM = template.heightMM
        let set = (template.elements as? Set<LabelElement>) ?? []
        elements = set.sorted { $0.order < $1.order }.map { DraftLabelElement(source: $0) }
    }

    private func save() {
        let template: LabelTemplate
        if let id = templateID,
           let existing = try? viewContext.existingObject(with: id) as? LabelTemplate {
            template = existing
        } else {
            template = LabelTemplate(context: viewContext)
            template.id = UUID()
            template.createdAt = Date()
            template.isArchived = false
        }
        template.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        template.widthMM = widthMM
        template.heightMM = heightMM

        let existingByID: [UUID: LabelElement] = {
            let set = (template.elements as? Set<LabelElement>) ?? []
            var map: [UUID: LabelElement] = [:]
            for e in set { if let id = e.id { map[id] = e } }
            return map
        }()
        let keptIDs = Set(elements.map { $0.id })
        for (id, existing) in existingByID where !keptIDs.contains(id) {
            viewContext.delete(existing)
        }

        for (index, draft) in elements.enumerated() {
            let e = existingByID[draft.id] ?? LabelElement(context: viewContext)
            if e.id == nil { e.id = draft.id }
            e.order = Int16(index)
            e.x = draft.x
            e.y = draft.y
            e.width = draft.width
            e.height = draft.height
            e.fieldKey = draft.fieldKey
            e.customText = draft.customText
            e.fontName = draft.fontName
            e.fontSize = draft.fontSize
            e.inset = draft.inset
            e.bold = draft.bold
            e.italic = draft.italic
            e.underline = draft.underline
            e.alignment = draft.alignment.rawValue
            e.textColorHex = draft.textColorHex
            e.borderWidth = draft.borderWidth
            e.borderColorHex = draft.borderColorHex
            e.backgroundColorHex = draft.backgroundColorHex
            e.template = template
        }

        do {
            try viewContext.save()
            dismiss()
        } catch {
            viewContext.rollback()
        }
    }
}
