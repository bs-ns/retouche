import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Editor state (single window, single document).
@MainActor
final class EditorDocument: ObservableObject {
    static let shared = EditorDocument()

    @Published private(set) var image: CGImage?
    @Published private(set) var scale: CGFloat = 2
    @Published var annotations: [Annotation] = []
    @Published var selection: UUID?
    @Published var tool: Tool = .arrow {
        didSet {
            if tool != .crop { cropRect = nil }
            // When switching tools, the style bar shows the tool rather than the old selection.
            if tool != oldValue && tool != .select { selection = nil }
        }
    }
    /// Tool settings (colour, thickness…) and frame settings are remembered between launches.
    @Published var styles: [Tool: ToolStyle] = EditorDocument.savedStyles() {
        didSet { EditorDocument.save(styles) }
    }
    @Published var frameStyle: FrameStyle = EditorDocument.savedFrameStyle() {
        didSet { EditorDocument.save(frameStyle) }
    }
    @Published var showFramePanel = false
    @Published var cropRect: CGRect?
    @Published var aspect: AspectPreset = .free {
        didSet {
            // Apply the new aspect ratio to the area already drawn.
            guard let r = cropRect?.standardized, let ratio = aspect.ratio else { return }
            let fitted = Geo.rect(from: CGPoint(x: r.minX, y: r.minY), to: CGPoint(x: r.maxX, y: r.maxY), ratio: ratio)
                .intersection(CGRect(origin: .zero, size: imageSize))
            cropRect = fitted.isNull ? nil : fitted
        }
    }
    @Published var zoom: CGFloat = 1
    @Published var fitToWindow = true
    @Published var toast: String?
    @Published var busy = false
    @Published var findingsSheet: FindingsSheetModel?
    @Published var findingsMode: RedactMode = .solid
    /// Ask before quitting when an image is open (can be turned off in the alert or the app menu).
    @Published var confirmQuit: Bool = UserDefaults.standard.object(forKey: "confirmQuit") as? Bool ?? true {
        didSet { UserDefaults.standard.set(confirmQuit, forKey: "confirmQuit") }
    }

    @Published private var undoStack: [Snapshot] = []
    @Published private var redoStack: [Snapshot] = []
    private var lastUndoKey: String?
    private var lastUndoDate = Date.distantPast

    /// Zoom actually displayed (set by the canvas, including in fit-to-window mode).
    var displayedZoom: CGFloat = 1

    // MARK: Derived values

    var imageSize: CGSize { image.map { CGSize(width: $0.width, height: $0.height) } ?? .zero }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var hasImage: Bool { image != nil }

    func scene(extra: Annotation? = nil, hidden: UUID? = nil) -> RenderScene? {
        guard let image else { return nil }
        var list = annotations
        if let extra { list.append(extra) }
        return RenderScene(image: image, scale: scale, annotations: list, frame: frameStyle, hiddenID: hidden)
    }

    var compositionSize: CGSize { scene()?.size ?? .zero }
    var padding: CGFloat { scene()?.padding ?? 0 }

    var selectedIndex: Int? { annotations.firstIndex { $0.id == selection } }
    var selectedAnnotation: Annotation? { selectedIndex.map { annotations[$0] } }

    /// Tool whose style is shown: the selected annotation's, otherwise the current tool.
    var activeTool: Tool { selectedAnnotation?.tool ?? tool }

    var activeStyle: ToolStyle {
        if let a = selectedAnnotation { return a.style }
        return styles[tool] ?? ToolStyle.defaults(for: tool)
    }

    /// Changes the displayed style: the selected annotation and the tool's remembered style.
    func updateStyle(key: String, _ change: (inout ToolStyle) -> Void) {
        let t = activeTool
        var s = activeStyle
        change(&s)
        styles[t] = s
        if let i = selectedIndex {
            registerUndo(coalescing: "style-\(key)-\(annotations[i].id)")
            annotations[i].apply(s)
            if case let .arrow(start, end, control) = annotations[i].kind {
                if s.curved && control == nil {
                    annotations[i].kind = .arrow(start: start, end: end, control: Self.defaultCurve(start, end))
                } else if !s.curved && control != nil {
                    annotations[i].kind = .arrow(start: start, end: end, control: nil)
                }
            }
        }
    }

    static func defaultCurve(_ s: CGPoint, _ e: CGPoint) -> CGPoint {
        let m = CGPoint.midpoint(s, e)
        let d = e - s
        return m + CGPoint(x: d.y, y: -d.x) * 0.25
    }

    func style(for t: Tool) -> ToolStyle { styles[t] ?? ToolStyle.defaults(for: t) }

    // MARK: Undo / redo

    private var snapshot: Snapshot { Snapshot(image: image, scale: scale, annotations: annotations) }

    /// Call BEFORE a change. `coalescing` groups continuous changes (sliders).
    func registerUndo(coalescing key: String? = nil) {
        let now = Date()
        if let key, key == lastUndoKey, now.timeIntervalSince(lastUndoDate) < 1.5 {
            lastUndoDate = now
            return
        }
        undoStack.append(snapshot)
        if undoStack.count > 300 { undoStack.removeFirst() }
        redoStack.removeAll()
        lastUndoKey = key
        lastUndoDate = now
    }

    func undo() {
        guard let s = undoStack.popLast() else { return }
        redoStack.append(snapshot)
        restore(s)
    }

    func redo() {
        guard let s = redoStack.popLast() else { return }
        undoStack.append(snapshot)
        restore(s)
    }

    private func restore(_ s: Snapshot) {
        let imageChanged = s.image !== image
        image = s.image
        scale = s.scale
        annotations = s.annotations
        if selectedIndex == nil { selection = nil }
        cropRect = nil
        lastUndoKey = nil
        if imageChanged { fitToWindow = true }
    }

    // MARK: Image

    func load(_ cg: CGImage, scale newScale: CGFloat) {
        if image != nil { registerUndo() }
        image = cg
        scale = newScale
        annotations = []
        selection = nil
        cropRect = nil
        fitToWindow = true
        if tool == .crop { tool = .arrow }
        removeWindowShadow()
    }

    /// A window screenshot keeps its drop shadow in a transparent margin: crop it away,
    /// as a separate undo step so ⌘Z brings the shadow back.
    private func removeWindowShadow() {
        guard let img = image, let r = Effects.opaqueBounds(for: img),
              let cropped = img.cropping(to: r) else { return }
        registerUndo()
        image = cropped
        annotations = annotations.map { $0.translated(by: CGSize(width: -r.minX, height: -r.minY)) }
        show(tr("Window shadow removed (⌘Z to keep it)", "Ombre de la fenêtre retirée (⌘Z pour la garder)"))
    }

    /// Adds a second capture to the right of, or below, the current image.
    func append(_ other: CGImage, otherScale: CGFloat, below: Bool) {
        guard let base = image else { load(other, scale: otherScale); return }
        let f = scale / otherScale
        let ow = (CGFloat(other.width) * f).rounded(), oh = (CGFloat(other.height) * f).rounded()
        let bw = CGFloat(base.width), bh = CGFloat(base.height)
        let gap = (8 * scale).rounded()
        let size = below ? CGSize(width: max(bw, ow), height: bh + gap + oh)
                         : CGSize(width: bw + gap + ow, height: max(bh, oh))
        guard let ctx = Exporter.makeContext(size: size, colorSpace: Effects.colorSpace(for: base)) else { return }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.interpolationQuality = .high
        Renderer.drawImage(base, in: CGRect(x: 0, y: 0, width: bw, height: bh), ctx: ctx)
        let otherRect = below ? CGRect(x: 0, y: bh + gap, width: ow, height: oh)
                              : CGRect(x: bw + gap, y: 0, width: ow, height: oh)
        Renderer.drawImage(other, in: otherRect, ctx: ctx)
        guard let combined = ctx.makeImage() else { return }
        registerUndo()
        image = combined
        fitToWindow = true
        show(below ? tr("Capture added below", "Capture ajoutée en dessous")
                    : tr("Capture added on the right", "Capture ajoutée à droite"))
    }

    // MARK: Crop

    func applyCrop() {
        guard let img = image, let rect = cropRect else { return }
        let r = rect.standardized.integral.intersection(CGRect(origin: .zero, size: imageSize))
        guard !r.isNull, r.width >= 2, r.height >= 2, let cropped = img.cropping(to: r) else { return }
        registerUndo()
        image = cropped
        annotations = annotations.map { $0.translated(by: CGSize(width: -r.minX, height: -r.minY)) }
        cropRect = nil
        fitToWindow = true
        show(tr("Cropped to", "Rognée à") + " \(Int(r.width)) × \(Int(r.height)) px")
    }

    func autoTrim() {
        guard let img = image else { return }
        // Transparent margins first (window shadow), then uniform-colour borders.
        guard let r = Effects.opaqueBounds(for: img) ?? Effects.trimRect(for: img),
              r.size != imageSize else { show(tr("No uniform border to trim", "Aucun bord uniforme à rogner")); return }
        cropRect = r
        applyCrop()
    }

    // MARK: Editing

    var nextBadgeNumber: Int {
        let numbers = annotations.compactMap { a -> Int? in
            if case let .badge(_, n) = a.kind { return n }
            return nil
        }
        return (numbers.max() ?? 0) + 1
    }

    func deleteSelection() {
        guard let i = selectedIndex else { return }
        registerUndo()
        let removed = annotations.remove(at: i)
        selection = nil
        if case .badge = removed.kind { renumberBadges() }
    }

    /// Renumbers badges 1, 2, 3… keeping their order.
    func renumberBadges() {
        let order = annotations.indices.compactMap { i -> (Int, Int)? in
            if case let .badge(_, n) = annotations[i].kind { return (i, n) }
            return nil
        }.sorted { $0.1 < $1.1 }
        for (rank, entry) in order.enumerated() {
            if case let .badge(c, _) = annotations[entry.0].kind {
                annotations[entry.0].kind = .badge(center: c, number: rank + 1)
            }
        }
    }

    func nudgeSelection(_ d: CGSize) {
        guard let i = selectedIndex else { return }
        registerUndo(coalescing: "nudge-\(annotations[i].id)")
        annotations[i] = annotations[i].translated(by: d)
    }

    func bringToFront() {
        guard let i = selectedIndex else { return }
        registerUndo()
        annotations.append(annotations.remove(at: i))
    }

    func sendToBack() {
        guard let i = selectedIndex else { return }
        registerUndo()
        annotations.insert(annotations.remove(at: i), at: 0)
    }

    func duplicateSelection() {
        guard let a = selectedAnnotation else { return }
        registerUndo()
        var copy = a.translated(by: CGSize(width: 12 * scale, height: 12 * scale))
        copy.id = UUID()
        if case let .badge(c, _) = copy.kind { copy.kind = .badge(center: c, number: nextBadgeNumber) }
        annotations.append(copy)
        selection = copy.id
    }

    func clearAnnotations() {
        guard !annotations.isEmpty else { return }
        registerUndo()
        annotations.removeAll()
        selection = nil
    }

    func setAllFindings(_ on: Bool) {
        guard var sheet = findingsSheet else { return }
        for i in sheet.findings.indices { sheet.findings[i].include = on }
        findingsSheet = sheet
    }

    // MARK: Saved settings

    private static let stylesKey = "toolStyles"
    private static let frameKey = "frameStyle"

    static func savedStyles() -> [Tool: ToolStyle] {
        var result = ToolStyle.allDefaults
        guard let data = UserDefaults.standard.data(forKey: stylesKey),
              let saved = try? JSONDecoder().decode([String: ToolStyle].self, from: data) else { return result }
        for (key, style) in saved {
            if let tool = Tool(rawValue: key) { result[tool] = style }
        }
        return result
    }

    static func save(_ styles: [Tool: ToolStyle]) {
        let byName = Dictionary(uniqueKeysWithValues: styles.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(byName) {
            UserDefaults.standard.set(data, forKey: stylesKey)
        }
    }

    static func savedFrameStyle() -> FrameStyle {
        guard let data = UserDefaults.standard.data(forKey: frameKey),
              let saved = try? JSONDecoder().decode(FrameStyle.self, from: data) else { return FrameStyle() }
        return saved
    }

    static func save(_ frame: FrameStyle) {
        if let data = try? JSONEncoder().encode(frame) {
            UserDefaults.standard.set(data, forKey: frameKey)
        }
    }

    /// Back to the original colours, thicknesses and frame.
    func resetSettings() {
        styles = ToolStyle.allDefaults
        frameStyle = FrameStyle()
        show(tr("Tool settings reset", "Réglages des outils réinitialisés"))
    }

    // MARK: Zoom

    func setZoom(_ z: CGFloat) {
        zoom = min(max(z, 0.05), 16)
        fitToWindow = false
    }
    func zoomIn() { setZoom(displayedZoom * 1.25) }
    func zoomOut() { setZoom(displayedZoom / 1.25) }
    func zoomToFit() { fitToWindow = true }
    func actualSize() { setZoom(1 / scale) }

    // MARK: Toast message

    func show(_ message: String) {
        toast = message
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if self.toast == message { self.toast = nil }
        }
    }
}
