import AppKit
import Combine
import SwiftUI

/// Drawing area: shows the annotated image and handles mouse, keyboard and drag and drop.
final class CanvasView: NSView, NSTextFieldDelegate {
    let doc: EditorDocument
    private var cancellable: AnyCancellable?

    /// Top-left corner of the composition, in view coordinates.
    private var origin: CGPoint = .zero
    /// View points per image pixel.
    private var z: CGFloat = 1
    /// Room left around the image for the glass sidebar (left) and the status pill (bottom).
    private var insets: NSEdgeInsets {
        NSEdgeInsets(top: 24, left: ContentView.sidebarWidth + 44, bottom: 60, right: 28)
    }

    private enum Drag {
        case none
        case creating(start: CGPoint)
        case moving(id: UUID, original: Annotation, start: CGPoint)
        case handle(id: UUID, handle: HandleID, original: Annotation)
        case newCrop(start: CGPoint)
        case moveCrop(original: CGRect, start: CGPoint)
        case resizeCrop(corner: Int, original: CGRect)
    }
    private var drag: Drag = .none
    private var draft: Annotation?
    private var didRegisterUndo = false

    private var textField: NSTextField?
    private var editingID: UUID?
    private var editingOrigin: CGPoint = .zero

    init(doc: EditorDocument) {
        self.doc = doc
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        registerForDraggedTypes([.fileURL, .png, .tiff])
        cancellable = doc.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refresh() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let window = self.window { WindowCloseGuard.install(on: window) }
            self.window?.makeFirstResponder(self)
            self.refresh()
        }
    }

    @objc func clipFrameChanged(_ note: Notification) {
        updateLayout()
        needsDisplay = true
    }

    func refresh() {
        updateLayout()
        styleEditingField()
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    // MARK: Layout and conversions

    func updateLayout() {
        guard let clip = enclosingScrollView?.contentView else { return }
        let avail = clip.bounds.size
        let comp = doc.compositionSize
        guard comp.width > 0, comp.height > 0 else {
            if frame.size != avail { setFrameSize(avail) }
            origin = .zero
            return
        }
        if doc.fitToWindow {
            let fit = min((avail.width - insets.left - insets.right) / comp.width,
                          (avail.height - insets.top - insets.bottom) / comp.height)
            z = max(min(fit, 1 / doc.scale), 0.02)
        } else {
            z = doc.zoom
        }
        let zoomChanged = abs(z - doc.displayedZoom) > 0.0001
        doc.displayedZoom = z
        let content = CGSize(width: comp.width * z, height: comp.height * z)
        let ins = insets
        let size = CGSize(width: max(avail.width, content.width + ins.left + ins.right),
                          height: max(avail.height, content.height + ins.top + ins.bottom))
        if frame.size != size {
            // When zooming, keep the same image point at the centre of the window.
            let visible = clip.bounds
            let rel = CGPoint(x: frame.width > 0 ? visible.midX / frame.width : 0.5,
                              y: frame.height > 0 ? visible.midY / frame.height : 0.5)
            setFrameSize(size)
            if zoomChanged, let scroll = enclosingScrollView {
                let x = min(max(0, rel.x * size.width - visible.width / 2), max(0, size.width - visible.width))
                let y = min(max(0, rel.y * size.height - visible.height / 2), max(0, size.height - visible.height))
                clip.scroll(to: CGPoint(x: x, y: y))
                scroll.reflectScrolledClipView(clip)
            }
        }
        origin = CGPoint(x: (ins.left + (size.width - ins.left - ins.right - content.width) / 2).rounded(),
                         y: (ins.top + (size.height - ins.top - ins.bottom - content.height) / 2).rounded())
        positionEditingField()
    }

    private var pad: CGFloat { doc.padding }

    private func toDoc(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - origin.x) / z - pad, y: (p.y - origin.y) / z - pad)
    }

    private func toView(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x + pad) * z + origin.x, y: (p.y + pad) * z + origin.y)
    }

    private func location(_ e: NSEvent) -> CGPoint { toDoc(convert(e.locationInWindow, from: nil)) }

    private var imageBounds: CGRect { CGRect(origin: .zero, size: doc.imageSize) }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.underPageBackgroundColor.setFill()
        dirtyRect.fill()
        guard let ctx = NSGraphicsContext.current?.cgContext,
              let scene = doc.scene(extra: draft, hidden: editingID) else { return }

        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)

        // Checkerboard wherever the result will be transparent.
        let alpha = scene.image.alphaInfo
        let imageIsOpaque = alpha == CGImageAlphaInfo.none || alpha == .noneSkipFirst || alpha == .noneSkipLast
        if (scene.frame.enabled && scene.frame.transparent) || (!scene.frame.enabled && !imageIsOpaque) {
            drawCheckerboard(ctx, size: CGSize(width: scene.size.width * z, height: scene.size.height * z),
                             visible: dirtyRect.offsetBy(dx: -origin.x, dy: -origin.y))
        }

        ctx.scaleBy(x: z, y: z)

        if !scene.frame.enabled {
            if imageIsOpaque {
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 12, color: CGColor(gray: 0, alpha: 0.3))
                ctx.setFillColor(CGColor(gray: 1, alpha: 1))
                ctx.fill(CGRect(origin: .zero, size: scene.size))
                ctx.restoreGState()
            }
        }

        ctx.interpolationQuality = z >= 1 ? .none : .high
        Renderer.draw(scene, in: ctx)

        ctx.translateBy(x: scene.padding, y: scene.padding)
        drawOverlays(ctx, scene: scene)
        ctx.restoreGState()
    }

    /// Grey checkerboard in view points (constant square size whatever the zoom).
    private func drawCheckerboard(_ ctx: CGContext, size: CGSize, visible: CGRect) {
        let square: CGFloat = 8
        let area = CGRect(origin: .zero, size: size).intersection(visible)
        guard !area.isNull, area.width > 0, area.height > 0 else { return }
        ctx.saveGState()
        ctx.setFillColor(CGColor(gray: 0.96, alpha: 1))
        ctx.fill(area)
        ctx.setFillColor(CGColor(gray: 0.84, alpha: 1))
        // Only the squares inside the area being redrawn.
        let cols = Int(ceil(size.width / square)), rows = Int(ceil(size.height / square))
        let firstRow = max(0, Int(area.minY / square)), lastRow = min(rows, Int(ceil(area.maxY / square)))
        let firstCol = max(0, Int(area.minX / square)), lastCol = min(cols, Int(ceil(area.maxX / square)))
        guard firstRow < lastRow, firstCol < lastCol else { ctx.restoreGState(); return }
        for row in firstRow..<lastRow {
            let start = firstCol + ((firstCol + row) % 2 == 0 ? 0 : 1)
            for col in stride(from: start, to: lastCol, by: 2) {
                ctx.addRect(CGRect(x: CGFloat(col) * square, y: CGFloat(row) * square,
                                   width: min(square, size.width - CGFloat(col) * square),
                                   height: min(square, size.height - CGFloat(row) * square)))
            }
        }
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func drawOverlays(_ ctx: CGContext, scene: RenderScene) {
        let px = 1 / z
        let accent = NSColor.controlAccentColor.cgColor

        // Preview of the areas found by sensitive information detection.
        if let sheet = doc.findingsSheet {
            ctx.saveGState()
            ctx.setLineWidth(2 * px)
            ctx.setLineDash(phase: 0, lengths: [5 * px, 3 * px])
            for f in sheet.findings {
                ctx.setStrokeColor(f.include ? CGColor(srgbRed: 1, green: 0.2, blue: 0.2, alpha: 1)
                                             : CGColor(gray: 0.5, alpha: 0.8))
                ctx.stroke(f.rect)
            }
            ctx.restoreGState()
        }

        // Crop.
        if doc.tool == .crop, let r = doc.cropRect?.standardized {
            ctx.saveGState()
            let shade = CGMutablePath()
            shade.addRect(CGRect(origin: .zero, size: scene.imageSize))
            shade.addRect(r)
            ctx.addPath(shade)
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.55))
            ctx.fillPath(using: .evenOdd)

            ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.45))
            ctx.setLineWidth(px)
            for i in 1...2 {
                let x = r.minX + r.width * CGFloat(i) / 3
                let y = r.minY + r.height * CGFloat(i) / 3
                ctx.move(to: CGPoint(x: x, y: r.minY)); ctx.addLine(to: CGPoint(x: x, y: r.maxY))
                ctx.move(to: CGPoint(x: r.minX, y: y)); ctx.addLine(to: CGPoint(x: r.maxX, y: y))
            }
            ctx.strokePath()
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
            ctx.setLineWidth(1.5 * px)
            ctx.stroke(r)
            for c in r.corners { drawHandle(ctx, at: c, px: px, accent: accent, filled: false) }
            drawLabel(ctx, "\(Int(r.width.rounded())) × \(Int(r.height.rounded())) px",
                      at: CGPoint(x: r.minX, y: r.minY - 24 * px), px: px)
            ctx.restoreGState()
        }

        // Selection.
        if let a = doc.selectedAnnotation, a.id != editingID {
            ctx.saveGState()
            let b = a.bounds(scale: doc.scale).insetBy(dx: -4 * px, dy: -4 * px)
            ctx.setStrokeColor(accent)
            ctx.setLineWidth(px)
            ctx.setLineDash(phase: 0, lengths: [4 * px, 3 * px])
            ctx.stroke(b)
            ctx.setLineDash(phase: 0, lengths: [])
            for h in a.handles() {
                drawHandle(ctx, at: h.point, px: px, accent: accent, filled: h.id == .control || h.id == .source)
            }
            ctx.restoreGState()
        }
    }

    private func drawHandle(_ ctx: CGContext, at p: CGPoint, px: CGFloat, accent: CGColor, filled: Bool) {
        let r = 5 * px
        let rect = CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)
        ctx.setFillColor(filled ? accent : CGColor(gray: 1, alpha: 1))
        ctx.fillEllipse(in: rect)
        ctx.setStrokeColor(filled ? CGColor(gray: 1, alpha: 1) : accent)
        ctx.setLineWidth(1.5 * px)
        ctx.strokeEllipse(in: rect)
    }

    private func drawLabel(_ ctx: CGContext, _ text: String, at p: CGPoint, px: CGFloat) {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11 * px, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let size = Renderer.textSize(text, attributes: attrs)
        let bg = CGRect(x: p.x, y: p.y, width: size.width + 10 * px, height: size.height + 4 * px)
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.7))
        ctx.addPath(Renderer.roundedPath(bg, radius: 4 * px))
        ctx.fillPath()
        Renderer.drawString(NSAttributedString(string: text, attributes: attrs),
                            in: CGRect(x: p.x + 5 * px, y: p.y + 2 * px, width: size.width, height: size.height),
                            ctx: ctx)
    }

    // MARK: Hit testing

    private func annotation(at p: CGPoint) -> Annotation? {
        let t = 4 / z
        return doc.annotations.reversed().first { $0.hitTest(p, tolerance: t, scale: doc.scale) }
    }

    private func handleHit(at p: CGPoint) -> (annotation: Annotation, handle: HandleID)? {
        guard let a = doc.selectedAnnotation else { return nil }
        let t = 7 / z
        for h in a.handles() where h.point.distance(to: p) <= t {
            return (a, h.id)
        }
        return nil
    }

    // MARK: Mouse

    override func mouseDown(with e: NSEvent) {
        if textField != nil {
            // A click outside the field commits the current text without creating anything else.
            endTextEditing(commit: true)
            return
        }
        window?.makeFirstResponder(self)
        guard doc.hasImage else { return }
        let p = location(e)
        let shift = e.modifierFlags.contains(.shift)
        let command = e.modifierFlags.contains(.command)
        didRegisterUndo = false

        if doc.tool == .crop {
            cropMouseDown(p, clickCount: e.clickCount)
            return
        }

        if e.clickCount == 2, let a = annotation(at: p), case .text = a.kind {
            doc.selection = a.id
            beginEditingText(existing: a)
            return
        }

        if let hit = handleHit(at: p) {
            drag = .handle(id: hit.annotation.id, handle: hit.handle, original: hit.annotation)
            return
        }

        if doc.tool == .select || command {
            if let a = annotation(at: p) {
                doc.selection = a.id
                drag = .moving(id: a.id, original: a, start: p)
            } else {
                doc.selection = nil
                drag = .none
            }
            return
        }

        switch doc.tool {
        case .text:
            if let a = annotation(at: p), case .text = a.kind {
                doc.selection = a.id
                beginEditingText(existing: a)
            } else {
                doc.selection = nil
                beginEditingText(at: p)
            }
        case .badge:
            doc.registerUndo()
            let a = Annotation(kind: .badge(center: p, number: doc.nextBadgeNumber), style: doc.style(for: .badge))
            doc.annotations.append(a)
            doc.selection = a.id
            drag = .moving(id: a.id, original: a, start: p)
            didRegisterUndo = true
        default:
            doc.selection = nil
            drag = .creating(start: p)
            draft = makeDraft(from: p, to: p, shift: shift)
        }
        needsDisplay = true
    }

    override func mouseDragged(with e: NSEvent) {
        guard doc.hasImage else { return }
        let p = location(e)
        let shift = e.modifierFlags.contains(.shift)

        switch drag {
        case .none:
            return
        case let .creating(start):
            if doc.tool == .pen, case let .pen(pts)? = draft?.kind {
                if let last = pts.last, last.distance(to: p) >= 1.5 / z {
                    draft?.kind = .pen(pts + [p])
                }
            } else {
                draft = makeDraft(from: start, to: p, shift: shift)
            }
        case let .moving(id, original, start):
            replace(id, with: original.moved(by: CGSize(width: p.x - start.x, height: p.y - start.y)))
        case let .handle(id, handle, original):
            replace(id, with: original.movingHandle(handle, to: p, constrain: shift, scale: doc.scale))
        case let .newCrop(start):
            doc.cropRect = clampCrop(Geo.rect(from: start, to: p, ratio: doc.aspect.ratio))
        case let .moveCrop(original, start):
            var r = original.offsetBy(dx: p.x - start.x, dy: p.y - start.y)
            r.origin.x = min(max(0, r.origin.x), imageBounds.width - r.width)
            r.origin.y = min(max(0, r.origin.y), imageBounds.height - r.height)
            doc.cropRect = r
        case let .resizeCrop(corner, original):
            let fixed = original.corners[(corner + 2) % 4]
            doc.cropRect = clampCrop(Geo.rect(from: fixed, to: p, ratio: doc.aspect.ratio))
        }
        autoscroll(with: e)
        needsDisplay = true
    }

    override func mouseUp(with e: NSEvent) {
        defer {
            drag = .none
            draft = nil
            didRegisterUndo = false
            needsDisplay = true
        }
        switch drag {
        case .creating:
            guard let d = draft, d.isMeaningful(scale: doc.scale) else { return }
            doc.registerUndo()
            doc.annotations.append(d)
            doc.selection = d.id
        case .newCrop:
            if let r = doc.cropRect, r.width < 3 || r.height < 3 { doc.cropRect = nil }
        default:
            break
        }
    }

    private func replace(_ id: UUID, with a: Annotation) {
        guard let i = doc.annotations.firstIndex(where: { $0.id == id }) else { return }
        if !didRegisterUndo {
            doc.registerUndo()
            didRegisterUndo = true
        }
        doc.annotations[i] = a
    }

    private func cropMouseDown(_ p: CGPoint, clickCount: Int) {
        if let r = doc.cropRect?.standardized {
            if clickCount == 2, r.contains(p) {
                doc.applyCrop()
                return
            }
            let t = 8 / z
            if let i = r.corners.firstIndex(where: { $0.distance(to: p) <= t }) {
                drag = .resizeCrop(corner: i, original: r)
                return
            }
            if r.contains(p) {
                drag = .moveCrop(original: r, start: p)
                return
            }
        }
        doc.cropRect = nil
        drag = .newCrop(start: p)
    }

    private func clampCrop(_ r: CGRect) -> CGRect? {
        let c = r.intersection(imageBounds)
        return c.isNull ? nil : c
    }

    private func makeDraft(from s: CGPoint, to p: CGPoint, shift: Bool) -> Annotation? {
        let tool = doc.tool
        let style = doc.style(for: tool)
        let k = doc.scale
        let kind: Annotation.Kind
        switch tool {
        case .arrow:
            let e = shift ? Geo.snap45(from: s, to: p) : p
            let control = style.curved && s.distance(to: e) > 1 ? EditorDocument.defaultCurve(s, e) : nil
            kind = .arrow(start: s, end: e, control: control)
        case .rectangle:
            kind = .rectangle(shift ? Geo.squareRect(from: s, to: p) : CGRect(from: s, to: p))
        case .ellipse:
            kind = .ellipse(shift ? Geo.squareRect(from: s, to: p) : CGRect(from: s, to: p))
        case .redact:
            kind = .redact(CGRect(from: s, to: p))
        case .spotlight:
            kind = .spotlight(shift ? Geo.squareRect(from: s, to: p) : CGRect(from: s, to: p))
        case .highlighter:
            // Always horizontal: the height is that of the starting point.
            kind = .highlighter(y: s.y, x0: s.x, x1: p.x)
        case .pen:
            kind = .pen([s])
        case .magnifier:
            let radius = 70 * k
            let target = s.distance(to: p) < 6 * k ? defaultLoupeTarget(for: s, radius: radius) : p
            kind = .magnifier(source: s, target: target, radius: radius)
        default:
            return nil
        }
        return Annotation(kind: kind, style: style)
    }

    private func defaultLoupeTarget(for s: CGPoint, radius r: CGFloat) -> CGPoint {
        let offset = r * 1.6
        var t = CGPoint(x: s.x + offset, y: s.y - offset)
        if t.x + r > imageBounds.width { t.x = s.x - offset }
        if t.y - r < 0 { t.y = s.y + offset }
        return t
    }

    override func magnify(with e: NSEvent) {
        doc.setZoom(z * (1 + e.magnification))
    }

    override func scrollWheel(with e: NSEvent) {
        if e.modifierFlags.contains(.command) {
            doc.setZoom(z * (1 + e.scrollingDeltaY * 0.01))
        } else {
            super.scrollWheel(with: e)
        }
    }

    override func resetCursorRects() {
        let cursor: NSCursor
        switch doc.tool {
        case .select: cursor = .arrow
        case .text: cursor = .iBeam
        default: cursor = .crosshair
        }
        addCursorRect(visibleRect, cursor: cursor)
    }

    // MARK: Keyboard

    override func keyDown(with e: NSEvent) {
        let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        let k = doc.scale

        switch e.keyCode {
        case 51, 117: // Backspace, Forward Delete
            doc.deleteSelection()
            return
        case 53: // Escape
            if doc.tool == .crop && doc.cropRect != nil { doc.cropRect = nil } else { doc.selection = nil }
            return
        case 36, 76: // Return / Enter
            if doc.tool == .crop { doc.applyCrop() }
            return
        case 123, 124, 125, 126: // Arrow keys
            if doc.selection != nil, mods.subtracting(.shift).isEmpty {
                let step = (mods.contains(.shift) ? 10 : 1) * k
                let d: CGSize
                switch e.keyCode {
                case 123: d = CGSize(width: -step, height: 0)
                case 124: d = CGSize(width: step, height: 0)
                case 125: d = CGSize(width: 0, height: step)
                default: d = CGSize(width: 0, height: -step)
                }
                doc.nudgeSelection(d)
                return
            }
        default:
            break
        }

        if mods.isEmpty, let ch = e.charactersIgnoringModifiers?.lowercased().first,
           let t = Tool.allCases.first(where: { $0.shortcut == ch }) {
            doc.tool = t
            return
        }
        super.keyDown(with: e)
    }

    // MARK: Text editing

    private func beginEditingText(at p: CGPoint? = nil, existing: Annotation? = nil) {
        endTextEditing(commit: true)
        let a = existing ?? Annotation(kind: .text(origin: p ?? .zero, string: ""), style: doc.style(for: .text))
        guard case let .text(origin, string) = a.kind else { return }
        editingID = existing?.id
        editingOrigin = origin

        let tf = NSTextField(string: string)
        tf.isBordered = false
        tf.isBezeled = false
        tf.drawsBackground = true
        tf.focusRingType = .none
        tf.usesSingleLineMode = false
        tf.cell?.wraps = false
        tf.cell?.isScrollable = false
        tf.lineBreakMode = .byClipping
        tf.delegate = self
        textField = tf
        addSubview(tf)
        styleEditingField()
        window?.makeFirstResponder(tf)
        (tf.currentEditor() as? NSTextView)?.moveToEndOfDocument(nil)
        needsDisplay = true
    }

    private func editingStyle() -> ToolStyle {
        if let id = editingID, let a = doc.annotations.first(where: { $0.id == id }) { return a.style }
        return doc.style(for: .text)
    }

    private func styleEditingField() {
        guard let tf = textField else { return }
        let s = editingStyle()
        let probe = Annotation(kind: .text(origin: editingOrigin, string: ""), style: s)
        let font = NSFont.systemFont(ofSize: max(6, s.fontSize * doc.scale * z), weight: .semibold)
        if tf.font != font { tf.font = font }
        tf.textColor = s.color.nsColor
        tf.backgroundColor = s.textBackground ? Renderer.textBackgroundColor(for: probe).nsColor
                                              : NSColor.white.withAlphaComponent(0.55)
        positionEditingField()
    }

    private func positionEditingField() {
        guard let tf = textField, let font = tf.font else { return }
        let size = Renderer.textSize(tf.stringValue + "  ", attributes: [.font: font])
        let o = toView(editingOrigin)
        tf.frame = CGRect(x: o.x - 2, y: o.y, width: size.width + font.pointSize, height: size.height + 4)
    }

    private func endTextEditing(commit: Bool) {
        guard let tf = textField else { return }
        textField = nil
        let text = tf.stringValue
        let id = editingID
        editingID = nil
        tf.delegate = nil
        tf.removeFromSuperview()
        defer {
            window?.makeFirstResponder(self)
            needsDisplay = true
        }
        guard commit else { return }

        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if let id, let i = doc.annotations.firstIndex(where: { $0.id == id }) {
            guard case let .text(origin, old) = doc.annotations[i].kind else { return }
            if empty {
                doc.registerUndo()
                doc.annotations.remove(at: i)
                doc.selection = nil
            } else if old != text {
                doc.registerUndo()
                doc.annotations[i].kind = .text(origin: origin, string: text)
            }
        } else if !empty {
            doc.registerUndo()
            let a = Annotation(kind: .text(origin: editingOrigin, string: text), style: doc.style(for: .text))
            doc.annotations.append(a)
            doc.selection = a.id
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            DispatchQueue.main.async { [weak self] in self?.endTextEditing(commit: true) }
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            DispatchQueue.main.async { [weak self] in self?.endTextEditing(commit: false) }
            return true
        }
        return false
    }

    func controlTextDidChange(_ obj: Notification) {
        positionEditingField()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        endTextEditing(commit: true)
    }

    // MARK: Incoming drag and drop

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self, NSImage.self], options: nil) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let loaded = ImageLoader.read(from: sender.draggingPasteboard) else { return false }
        if NSEvent.modifierFlags.contains(.option), doc.hasImage {
            doc.append(loaded.0, otherScale: loaded.1, below: NSEvent.modifierFlags.contains(.shift))
        } else {
            doc.load(loaded.0, scale: loaded.1)
        }
        return true
    }
}

// MARK: - SwiftUI bridge

struct CanvasRepresentable: NSViewRepresentable {
    let doc: EditorDocument

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .underPageBackgroundColor
        scroll.borderType = .noBorder
        let canvas = CanvasView(doc: doc)
        scroll.documentView = canvas
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(canvas, selector: #selector(CanvasView.clipFrameChanged(_:)),
                                               name: NSView.frameDidChangeNotification, object: scroll.contentView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        (scroll.documentView as? CanvasView)?.refresh()
    }
}
