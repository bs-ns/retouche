import SwiftUI

/// Main window: glass sidebar on the left (tools, tool settings, image actions),
/// the image fills the rest of the window.
struct ContentView: View {
    @ObservedObject var doc: EditorDocument

    static let sidebarWidth: CGFloat = 276

    var body: some View {
        ZStack(alignment: .topLeading) {
            CanvasRepresentable(doc: doc)

            // Overlays centred on the image area (right of the sidebar).
            ZStack {
                if !doc.hasImage {
                    EmptyState()
                        .padding(32)
                        .glassPanel(cornerRadius: 28)
                        .allowsHitTesting(false)
                }
                if doc.busy {
                    ProgressView(tr("Reading text…", "Lecture du texte…"))
                        .padding(22)
                        .glassPanel()
                }
                VStack(spacing: 10) {
                    Spacer(minLength: 0)
                    if let message = doc.toast {
                        Text(message)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .glassCapsule()
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                            .allowsHitTesting(false)
                    }
                    HStack {
                        StatusBar(doc: doc)
                        Spacer(minLength: 0)
                    }
                }
                .padding(12)
                .animation(.easeInOut(duration: 0.2), value: doc.toast)
            }
            .padding(.leading, Self.sidebarWidth + 12)

            Sidebar(doc: doc)
                .frame(width: Self.sidebarWidth)
                .frame(maxHeight: .infinity)
                .glassPanel(cornerRadius: 22)
                .padding(10)
        }
        .frame(minWidth: 940, minHeight: 600)
        .toolbar { toolbarContent }
        .sheet(item: $doc.findingsSheet) { model in
            FindingsSheet(doc: doc, model: model)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            // Click: capture an area. Arrow: the other ways to bring an image in.
            Menu {
                Button(tr("Capture Screen Area", "Capturer une zone de l'écran")) { doc.captureRegion() }
                Button(tr("Paste", "Coller")) { doc.paste() }
                Button(tr("Open…", "Ouvrir…")) { doc.openPanel() }
                Divider()
                Button(tr("Paste on the Right", "Coller à droite")) { doc.paste(appendBelow: false) }
                    .disabled(!doc.hasImage)
                Button(tr("Paste Below", "Coller en dessous")) { doc.paste(appendBelow: true) }
                    .disabled(!doc.hasImage)
            } label: {
                Label(tr("New Capture", "Nouvelle capture"), systemImage: "camera.viewfinder")
                    .labelStyle(.titleAndIcon)
            } primaryAction: {
                doc.captureRegion()
            }
            .help(tr("Capture an area of the screen (⌘N)", "Capturer une zone de l'écran (⌘N)"))
        }
        ToolbarItemGroup(placement: .navigation) {
            Button { doc.undo() } label: {
                Label(tr("Undo", "Annuler"), systemImage: "arrow.uturn.backward")
            }
            .disabled(!doc.canUndo)
            .help(tr("Undo (⌘Z)", "Annuler (⌘Z)"))
            Button { doc.redo() } label: {
                Label(tr("Redo", "Rétablir"), systemImage: "arrow.uturn.forward")
            }
            .disabled(!doc.canRedo)
            .help(tr("Redo (⇧⌘Z)", "Rétablir (⇧⌘Z)"))
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button(tr("Save As…", "Enregistrer sous…")) { doc.savePanel() }
                Button(tr("Copy Text from Image", "Copier le texte de l'image")) { doc.copyRecognizedText() }
            } label: {
                Label(tr("Export", "Exporter"), systemImage: "square.and.arrow.up")
            }
            .disabled(!doc.hasImage)
            .help(tr("Save or export", "Enregistrer ou exporter"))
            Button { doc.copyResult() } label: {
                Label(tr("Copy", "Copier"), systemImage: "doc.on.doc")
                    .labelStyle(.titleAndIcon)
            }
            .prominentButton()
            .disabled(!doc.hasImage)
            .help(tr("Copy the annotated image (⌘C)", "Copier l'image annotée (⌘C)"))
        }
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @ObservedObject var doc: EditorDocument

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                SidebarLabel(tr("Tools", "Outils"))
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(Tool.allCases) { t in
                        ToolTile(tool: t, selected: doc.tool == t) { doc.tool = t }
                    }
                }
            }

            Inspector(doc: doc)

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 2) {
                SidebarLabel(tr("Image", "Image")).padding(.bottom, 4)
                ActionRow(symbol: "checkmark.shield", title: tr("Redact sensitive info", "Masquer les infos sensibles"),
                          shortcut: "⇧⌘M") { doc.detectSensitive() }
                    .disabled(!doc.hasImage || doc.busy)
                ActionRow(symbol: "text.viewfinder", title: tr("Copy text", "Copier le texte"),
                          shortcut: "⇧⌘T") { doc.copyRecognizedText() }
                    .disabled(!doc.hasImage || doc.busy)
                ActionRow(symbol: "square.dashed.inset.filled", title: tr("Frame and background", "Cadre et fond"),
                          shortcut: "⇧⌘F") { doc.showFramePanel.toggle() }
                    .popover(isPresented: $doc.showFramePanel, arrowEdge: .trailing) {
                        FramePanel(doc: doc)
                            .frame(width: 320, height: 480)
                    }
            }
        }
        .padding(16)
    }
}

struct SidebarLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
    }
}

struct ToolTile: View {
    let tool: Tool
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: tool.symbol)
                .font(.system(size: 17))
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(selected ? Color.accentColor : Color.primary.opacity(0.06))
                )
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("\(tool.label) (\(String(tool.shortcut).uppercased()))")
        .accessibilityLabel(tool.label)
    }
}

struct ActionRow: View {
    let symbol: String
    let title: String
    let shortcut: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 15))
                    .frame(width: 20)
                Text(title)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(shortcut)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Inspector (settings of the current tool or selection)

struct Inspector: View {
    @ObservedObject var doc: EditorDocument

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Spacer()
                if doc.selection == nil {
                    Text(tr("key", "touche") + " " + String(doc.tool.shortcut).uppercased())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            content
            if doc.selection != nil {
                HStack(spacing: 6) {
                    IconButton(symbol: "plus.square.on.square", help: tr("Duplicate (⌘D)", "Dupliquer (⌘D)")) { doc.duplicateSelection() }
                    IconButton(symbol: "square.3.layers.3d.top.filled", help: tr("Bring to front (⇧⌘])", "Premier plan (⇧⌘])")) { doc.bringToFront() }
                    IconButton(symbol: "square.3.layers.3d.bottom.filled", help: tr("Send to back (⇧⌘[)", "Arrière-plan (⇧⌘[)")) { doc.sendToBack() }
                    IconButton(symbol: "trash", help: tr("Delete (⌫)", "Supprimer (⌫)")) { doc.deleteSelection() }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var title: String {
        if let a = doc.selectedAnnotation { return a.tool.label + tr(" (selected)", " (sélection)") }
        return doc.tool.label
    }

    @ViewBuilder
    private var content: some View {
        if !doc.hasImage {
            hint(tr("Paste a screenshot to get started.", "Colle une capture pour commencer."))
        } else if doc.selection == nil && doc.tool == .crop {
            cropControls
        } else if doc.selection == nil && doc.tool == .select {
            hint(tr("Click an annotation to edit it. Tip: ⌘-click selects with any tool.",
                    "Clique une annotation pour la modifier. Astuce : ⌘-clic sélectionne avec n'importe quel outil."))
        } else {
            styleControls(for: doc.activeTool)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var cropControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker(tr("Aspect", "Format"), selection: $doc.aspect) {
                ForEach(AspectPreset.allCases) { Text($0.label).tag($0) }
            }
            HStack {
                Button(tr("Crop", "Rogner")) { doc.applyCrop() }
                    .disabled(doc.cropRect == nil)
                Button(tr("Trim borders", "Rogner les bords")) { doc.autoTrim() }
            }
            hint(tr("Draw the area to keep. ↩ or double-click to apply, Esc to cancel.",
                    "Trace la zone à garder. ↩ ou double-clic pour valider, Échap pour annuler."))
        }
    }

    @ViewBuilder
    private func styleControls(for tool: Tool) -> some View {
        switch tool {
        case .redact:
            Picker("", selection: binding("mode", \.redactMode)) {
                ForEach(RedactMode.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if doc.activeStyle.redactMode == .solid {
                colorControls
            } else {
                slider(tr("Strength", "Intensité"), binding("lw", \.lineWidth), 2...30) { "\(Int($0))" }
            }
            if doc.activeStyle.redactMode == .blur {
                Label(tr("A light blur can sometimes be reversed: use \"Solid\" for sensitive data.",
                         "Un flou léger peut parfois être inversé : pour des données sensibles, préfère « Opaque »."),
                      systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .spotlight:
            slider(tr("Dimming", "Assombrissement"), binding("alpha", \.color.a), 0.2...0.9, step: 0.05) {
                "\(Int(($0 * 100).rounded()))" + tr("%", " %")
            }
            hint(tr("Several spotlights can light several areas.", "Plusieurs projecteurs peuvent éclairer plusieurs zones."))
        default:
            colorControls
            switch tool {
            case .arrow:
                slider(tr("Thickness", "Épaisseur"), binding("lw", \.lineWidth), 1...16) { "\(Int($0)) pt" }
                Toggle(tr("Curved arrow", "Flèche courbe"), isOn: binding("curved", \.curved))
            case .rectangle, .ellipse, .pen:
                slider(tr("Thickness", "Épaisseur"), binding("lw", \.lineWidth), 1...16) { "\(Int($0)) pt" }
            case .highlighter:
                slider(tr("Height", "Hauteur"), binding("lw", \.lineWidth), 6...48) { "\(Int($0)) pt" }
                hint(tr("Always horizontal.", "Toujours horizontal."))
            case .text:
                slider(tr("Size", "Taille"), binding("font", \.fontSize), 10...96) { "\(Int($0)) pt" }
                Toggle(tr("Background", "Fond"), isOn: binding("bg", \.textBackground))
                if doc.activeStyle.textBackground {
                    HStack {
                        Text(tr("Background colour", "Couleur du fond")).foregroundStyle(.secondary)
                        Spacer()
                        if doc.activeStyle.textBackgroundColor != nil {
                            Button(tr("Auto", "Auto")) {
                                doc.updateStyle(key: "bgcolor") { $0.textBackgroundColor = nil }
                            }
                            .controlSize(.small)
                            .help(tr("Automatic background that contrasts with the text colour",
                                     "Fond automatique contrasté avec la couleur du texte"))
                        }
                        ColorPicker("", selection: textBackgroundBinding, supportsOpacity: false)
                            .labelsHidden()
                    }
                    slider(tr("Background opacity", "Opacité du fond"), binding("bgalpha", \.textBackgroundOpacity), 0...1, step: 0.05) {
                        "\(Int(($0 * 100).rounded()))" + tr("%", " %")
                    }
                }
                hint(tr("↩ to confirm · ⌥↩ for a new line", "↩ valide · ⌥↩ nouvelle ligne"))
            case .badge:
                slider(tr("Size", "Taille"), binding("font", \.fontSize), 10...48) { "\(Int($0)) pt" }
                Button(tr("Renumber", "Renuméroter")) {
                    doc.registerUndo()
                    doc.renumberBadges()
                }
            case .magnifier:
                slider(tr("Thickness", "Épaisseur"), binding("lw", \.lineWidth), 1...10) { "\(Int($0)) pt" }
                slider(tr("Magnification", "Grossissement"), binding("zoom", \.zoomFactor), 1.5...5, step: 0.5) {
                    String(format: "×%.1f", $0)
                }
            default:
                EmptyView()
            }
        }
    }

    private var colorControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(tr("Colour", "Couleur")).foregroundStyle(.secondary)
                Spacer()
                ColorPicker("", selection: colorBinding, supportsOpacity: true)
                    .labelsHidden()
                    .help(tr("Other colour", "Autre couleur"))
            }
            HStack(spacing: 4) {
                ForEach(RGBA.palette, id: \.self) { c in
                    let selected = doc.activeStyle.color.sameHue(c)
                    Circle()
                        .fill(Color(nsColor: c.nsColor))
                        .frame(width: 18, height: 18)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
                        .padding(2)
                        .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: selected ? 2 : 0))
                        .contentShape(Circle())
                        .onTapGesture {
                            doc.updateStyle(key: "color") { $0.color = c.withAlpha($0.color.a) }
                        }
                }
            }
        }
    }

    /// Text background colour: the custom colour, or the automatic one while none is set.
    private var textBackgroundBinding: Binding<Color> {
        Binding(
            get: {
                let style = doc.activeStyle
                let probe = Annotation(kind: .text(origin: .zero, string: ""), style: style)
                return Color(nsColor: (style.textBackgroundColor ?? Renderer.autoTextBackground(for: probe)).nsColor)
            },
            set: { c in doc.updateStyle(key: "bgcolor") { $0.textBackgroundColor = RGBA(NSColor(c)).withAlpha(1) } }
        )
    }

    private var colorBinding: Binding<Color> {
        Binding(
            get: { Color(nsColor: doc.activeStyle.color.nsColor) },
            set: { c in doc.updateStyle(key: "color") { $0.color = RGBA(NSColor(c)) } }
        )
    }

    private func binding<V>(_ key: String, _ kp: WritableKeyPath<ToolStyle, V>) -> Binding<V> {
        Binding(
            get: { doc.activeStyle[keyPath: kp] },
            set: { v in doc.updateStyle(key: key) { $0[keyPath: kp] = v } }
        )
    }

    private func slider(_ title: String, _ value: Binding<CGFloat>, _ range: ClosedRange<CGFloat>,
                        step: CGFloat = 1, format: @escaping (CGFloat) -> String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).foregroundStyle(.secondary)
                Spacer()
                Text(format(value.wrappedValue)).monospacedDigit()
            }
            Slider(value: value, in: range, step: step)
                .controlSize(.small)
        }
    }
}

// MARK: - Frame panel

struct FramePanel: View {
    @ObservedObject var doc: EditorDocument

    var body: some View {
        Form {
            Section {
                Toggle(tr("Add a frame", "Ajouter un cadre"), isOn: $doc.frameStyle.enabled)
            } footer: {
                Text(tr("The frame is included when copying, exporting and dragging.", "Le cadre est inclus dans la copie, l'export et le glisser-déposer."))
            }
            Section(tr("Layout", "Mise en forme")) {
                LabeledContent(tr("Padding", "Marge")) {
                    Slider(value: $doc.frameStyle.padding, in: 0...150)
                }
                LabeledContent(tr("Rounded corners", "Coins arrondis")) {
                    Slider(value: $doc.frameStyle.cornerRadius, in: 0...40)
                }
                Toggle(tr("Drop shadow", "Ombre portée"), isOn: $doc.frameStyle.shadow)
            }
            .disabled(!doc.frameStyle.enabled)
            Section {
                Toggle(tr("Transparent", "Transparent"), isOn: $doc.frameStyle.transparent)
                HStack(spacing: 6) {
                    ForEach(FrameStyle.backgrounds, id: \.self) { c in
                        Circle()
                            .fill(Color(nsColor: c.nsColor))
                            .frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
                            .padding(2)
                            .overlay(Circle().strokeBorder(Color.accentColor,
                                                           lineWidth: doc.frameStyle.background == c ? 2 : 0))
                            .onTapGesture { doc.frameStyle.background = c }
                    }
                }
                .disabled(doc.frameStyle.transparent)
                .opacity(doc.frameStyle.transparent ? 0.4 : 1)
                ColorPicker(tr("Other colour", "Autre couleur"), selection: colorBinding(\.background), supportsOpacity: true)
                    .disabled(doc.frameStyle.transparent)
            } header: {
                Text(tr("Background", "Fond"))
            } footer: {
                if doc.frameStyle.transparent {
                    Text(tr("Kept in PNG and when copying. JPEG has no transparency: the background becomes white.",
                            "Conservé en PNG et à la copie. Le JPEG ne gère pas la transparence : le fond devient blanc."))
                }
            }
            .disabled(!doc.frameStyle.enabled)
            Section(tr("Border", "Bordure")) {
                LabeledContent(tr("Width", "Épaisseur")) {
                    Slider(value: $doc.frameStyle.borderWidth, in: 0...8)
                }
                ColorPicker(tr("Colour", "Couleur"), selection: colorBinding(\.borderColor), supportsOpacity: true)
            }
            .disabled(!doc.frameStyle.enabled)
        }
        .formStyle(.grouped)
    }

    private func colorBinding(_ kp: WritableKeyPath<FrameStyle, RGBA>) -> Binding<Color> {
        Binding(
            get: { Color(nsColor: doc.frameStyle[keyPath: kp].nsColor) },
            set: { doc.frameStyle[keyPath: kp] = RGBA(NSColor($0)) }
        )
    }
}

// MARK: - Sensitive info sheet
// No @State: SwiftUI macros are unavailable when building with the Command Line Tools alone.
// State lives in the document (so the canvas shows the checked areas live).

struct FindingsSheet: View {
    @ObservedObject var doc: EditorDocument
    let model: FindingsSheetModel

    private var findings: [SensitiveFinding] { doc.findingsSheet?.findings ?? [] }
    private var count: Int { findings.filter(\.include).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Sensitive information found", "Informations sensibles détectées")).font(.headline)
            Text(tr("Uncheck what can stay visible. The areas are outlined in red on the image.", "Décoche ce qui peut rester visible. Les zones sont encadrées en rouge sur l'image."))
                .foregroundStyle(.secondary)
            List {
                ForEach(SensitiveCategory.allCases) { cat in
                    FindingsSection(doc: doc, category: cat)
                }
            }
            .frame(minHeight: 240)
            HStack {
                Picker(tr("Redact as", "Masquer en"), selection: $doc.findingsMode) {
                    ForEach(RedactMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 330)
                Spacer()
                Button(tr("Check all", "Tout cocher")) { doc.setAllFindings(true) }
                Button(tr("Cancel", "Annuler"), role: .cancel) { doc.findingsSheet = nil }
                    .keyboardShortcut(.cancelAction)
                Button(tr("Redact", "Masquer") + " (\(count))") { doc.applyFindings(findings, mode: doc.findingsMode) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(count == 0)
            }
        }
        .padding(20)
        .frame(width: 620, height: 480)
    }
}

struct FindingsSection: View {
    @ObservedObject var doc: EditorDocument
    let category: SensitiveCategory

    private var indices: [Int] {
        guard let f = doc.findingsSheet?.findings else { return [] }
        return f.indices.filter { f[$0].category == category }
    }

    var body: some View {
        if !indices.isEmpty {
            Section(category.label) {
                ForEach(indices, id: \.self) { i in
                    FindingRow(doc: doc, index: i)
                }
            }
        }
    }
}

struct FindingRow: View {
    @ObservedObject var doc: EditorDocument
    let index: Int

    private var isOn: Binding<Bool> {
        Binding(
            get: { doc.findingsSheet?.findings[safe: index]?.include ?? false },
            set: { v in
                guard var sheet = doc.findingsSheet, sheet.findings.indices.contains(index) else { return }
                sheet.findings[index].include = v
                doc.findingsSheet = sheet
            }
        )
    }

    private var label: String { doc.findingsSheet?.findings[safe: index]?.text ?? "" }

    var body: some View {
        Toggle(isOn: isOn) {
            Text(label)
                .font(.system(.body, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

// MARK: - Status bar

struct StatusBar: View {
    @ObservedObject var doc: EditorDocument

    var body: some View {
        HStack(spacing: 14) {
            if doc.hasImage {
                Text("\(Int(doc.imageSize.width)) × \(Int(doc.imageSize.height)) px (@\(scaleText)x)")
                Text("Zoom " + "\(Int(((doc.fitToWindow ? doc.displayedZoom : doc.zoom) * doc.scale * 100).rounded()))" + tr("%", " %"))
                if !doc.annotations.isEmpty {
                    Text("\(doc.annotations.count) " + plural(doc.annotations.count, "annotation", "annotations", "annotation", "annotations"))
                }
            } else {
                Text(tr("No image", "Aucune image"))
            }
            if doc.hasImage {
                Label(tr("Drag image", "Glisser l'image"), systemImage: "hand.draw")
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                    .onDrag {
                        if let url = Exporter.temporaryPNG(doc), let provider = NSItemProvider(contentsOf: url) {
                            return provider
                        }
                        return NSItemProvider()
                    }
                    .help(tr("Drag this to Slack, Mail, Teams or the Finder", "Glisse ce bouton vers Slack, Mail, Teams ou le Finder"))
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .frame(height: 30)
        .glassCapsule()
    }

    private var scaleText: String {
        doc.scale == doc.scale.rounded() ? "\(Int(doc.scale))" : String(format: "%.1f", doc.scale)
    }
}

// MARK: - Empty state

struct EmptyState: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(.secondary)
            Text(tr("Paste a screenshot", "Colle une capture d'écran"))
                .font(.title2.weight(.semibold))
            VStack(spacing: 4) {
                Text(tr("⌘V to paste · ⌘N to capture an area", "⌘V pour coller · ⌘N pour capturer une zone"))
                Text(tr("or drop an image here", "ou glisse une image ici"))
            }
            .foregroundStyle(.secondary)
        }
    }
}
