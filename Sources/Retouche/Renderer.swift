import AppKit

/// Everything needed to draw: the image, its annotations and the frame.
struct RenderScene {
    var image: CGImage
    var scale: CGFloat
    var annotations: [Annotation]
    var frame: FrameStyle
    var hiddenID: UUID? = nil

    var imageSize: CGSize { CGSize(width: image.width, height: image.height) }
    var padding: CGFloat { frame.enabled ? (frame.padding * scale).rounded() : 0 }
    var size: CGSize { CGSize(width: imageSize.width + 2 * padding, height: imageSize.height + 2 * padding) }
}

/// Draws into a context whose origin is at the top left (y pointing down), in image pixels.
@MainActor
enum Renderer {

    // MARK: Full composition (frame + image + annotations)

    static func draw(_ scene: RenderScene, in ctx: CGContext) {
        let p = scene.padding
        let imageRect = CGRect(origin: CGPoint(x: p, y: p), size: scene.imageSize)
        let k = scene.scale
        let f = scene.frame
        let path = CGPath(roundedRect: imageRect,
                          cornerWidth: f.enabled ? min(f.cornerRadius * k, imageRect.width / 2) : 0,
                          cornerHeight: f.enabled ? min(f.cornerRadius * k, imageRect.height / 2) : 0,
                          transform: nil)

        if f.enabled {
            if !f.transparent {
                ctx.setFillColor(f.background.cgColor)
                ctx.fill(CGRect(origin: .zero, size: scene.size))
            }
            if f.shadow {
                // Shadow parameters ignore the CTM: compensate for the scale.
                let m = hypot(ctx.ctm.a, ctx.ctm.b)
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: -8 * k * m), blur: 28 * k * m,
                              color: CGColor(gray: 0, alpha: 0.35))
                ctx.addPath(path)
                ctx.setFillColor(CGColor(gray: 1, alpha: 1))
                ctx.fillPath()
                ctx.restoreGState()
            }
        }

        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.translateBy(x: p, y: p)
        drawContent(scene, in: ctx)
        ctx.restoreGState()

        if f.enabled && f.borderWidth > 0 {
            ctx.saveGState()
            ctx.addPath(path)
            ctx.setStrokeColor(f.borderColor.cgColor)
            ctx.setLineWidth(f.borderWidth * k)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    /// Image + annotations, in image coordinates.
    static func drawContent(_ scene: RenderScene, in ctx: CGContext) {
        let bounds = CGRect(origin: .zero, size: scene.imageSize)
        ctx.saveGState()
        ctx.clip(to: bounds)

        drawBase(scene, in: ctx)
        drawSpotlights(scene, in: ctx, bounds: bounds)

        for a in scene.annotations where a.id != scene.hiddenID {
            switch a.kind {
            case .redact, .spotlight: continue
            default: drawAnnotation(a, scene: scene, in: ctx)
            }
        }
        ctx.restoreGState()
    }

    /// Image + redacted areas. This is also what the magnifier shows, so it never reveals a redacted area.
    static func drawBase(_ scene: RenderScene, in ctx: CGContext) {
        let bounds = CGRect(origin: .zero, size: scene.imageSize)
        drawImage(scene.image, in: bounds, ctx: ctx)
        for a in scene.annotations {
            guard case let .redact(rect) = a.kind else { continue }
            let r = rect.standardized.intersection(bounds).integral.intersection(bounds)
            guard !r.isNull, r.width >= 1, r.height >= 1 else { continue }
            if a.redactMode == .solid {
                ctx.setFillColor(a.color.withAlpha(1).cgColor)
                ctx.fill(r)
            } else if let piece = Effects.redacted(image: scene.image, rect: r, mode: a.redactMode,
                                                   intensity: a.lineWidth * scene.scale) {
                drawImage(piece, in: r, ctx: ctx)
            }
        }
    }

    static func drawSpotlights(_ scene: RenderScene, in ctx: CGContext, bounds: CGRect) {
        let spots = scene.annotations.compactMap { a -> (CGRect, RGBA)? in
            if case let .spotlight(r) = a.kind { return (r.standardized, a.color) }
            return nil
        }
        guard let shade = spots.last?.1 else { return }
        let radius = 8 * scene.scale
        ctx.saveGState()
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setFillColor(shade.cgColor)
        ctx.fill(bounds)
        ctx.setBlendMode(.clear)
        for (r, _) in spots {
            ctx.addPath(roundedPath(r, radius: radius))
        }
        ctx.fillPath()
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    /// Rounded rectangle with a clamped radius (CGPath rejects a radius larger than half the size).
    static func roundedPath(_ r: CGRect, radius: CGFloat) -> CGPath {
        let rr = max(0, min(radius, r.width / 2, r.height / 2))
        return CGPath(roundedRect: r, cornerWidth: rr, cornerHeight: rr, transform: nil)
    }

    /// Draws a CGImage upright in a flipped context.
    static func drawImage(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    // MARK: Annotations

    static func drawAnnotation(_ a: Annotation, scene: RenderScene, in ctx: CGContext) {
        let k = scene.scale
        let lw = a.lineWidth * k
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(a.color.cgColor)
        ctx.setFillColor(a.color.cgColor)
        ctx.setLineWidth(lw)

        switch a.kind {
        case let .arrow(s, e, c):
            guard let paths = arrowPaths(start: s, end: e, control: c, lineWidth: lw, scale: k) else { return }
            ctx.addPath(paths.shaft)
            ctx.strokePath()
            ctx.addPath(paths.head)
            ctx.setLineWidth(max(1, lw * 0.5))
            ctx.drawPath(using: .fillStroke)

        case let .rectangle(r):
            ctx.addRect(r.standardized)
            ctx.strokePath()

        case let .ellipse(r):
            ctx.addEllipse(in: r.standardized)
            ctx.strokePath()

        case let .highlighter(y, x0, x1):
            let rect = highlighterRect(y: y, x0: x0, x1: x1, height: lw)
            ctx.setBlendMode(.multiply)
            ctx.addPath(roundedPath(rect, radius: 2 * k))
            ctx.fillPath()

        case let .pen(pts):
            ctx.addPath(smoothPath(pts))
            ctx.strokePath()

        case let .text(origin, string):
            drawText(a, origin: origin, string: string, scale: k, in: ctx)

        case let .badge(center, number):
            drawBadge(a, center: center, number: number, scale: k, in: ctx)

        case let .magnifier(source, target, radius):
            drawMagnifier(a, source: source, target: target, radius: radius, scene: scene, in: ctx)

        case .redact, .spotlight:
            break
        }
    }

    static func highlighterRect(y: CGFloat, x0: CGFloat, x1: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: min(x0, x1), y: y - height / 2, width: abs(x1 - x0), height: height)
    }

    static func arrowPaths(start: CGPoint, end: CGPoint, control: CGPoint?, lineWidth lw: CGFloat,
                           scale k: CGFloat) -> (shaft: CGPath, head: CGPath)? {
        let from = control ?? start
        let dir = (end - from).normalized
        guard dir != .zero, start.distance(to: end) > 0.5 else { return nil }
        let total = start.distance(to: end)
        let headLength = min(lw * 3 + 7 * k, total * 0.6)
        let halfWidth = headLength * 0.55
        let base = end - dir * headLength
        let perp = CGPoint(x: -dir.y, y: dir.x)

        let head = CGMutablePath()
        head.move(to: end)
        head.addLine(to: base + perp * halfWidth)
        head.addLine(to: base - perp * halfWidth)
        head.closeSubpath()

        let shaftEnd = base + dir * (headLength * 0.25)
        let shaft = CGMutablePath()
        shaft.move(to: start)
        if let c = control {
            shaft.addQuadCurve(to: shaftEnd, control: c)
        } else {
            shaft.addLine(to: shaftEnd)
        }
        return (shaft, head)
    }

    static func smoothPath(_ pts: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = pts.first else { return path }
        path.move(to: first)
        if pts.count < 3 {
            for p in pts.dropFirst() { path.addLine(to: p) }
            if pts.count == 1 { path.addLine(to: first) }
            return path
        }
        for i in 1..<(pts.count - 1) {
            path.addQuadCurve(to: CGPoint.midpoint(pts[i], pts[i + 1]), control: pts[i])
        }
        path.addLine(to: pts[pts.count - 1])
        return path
    }

    // MARK: Text

    static func textAttributes(_ a: Annotation, scale k: CGFloat) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: a.fontSize * k, weight: .semibold),
         .foregroundColor: a.color.nsColor]
    }

    static func textSize(_ string: String, attributes: [NSAttributedString.Key: Any]) -> CGSize {
        let s = NSAttributedString(string: string.isEmpty ? " " : string, attributes: attributes)
        let r = s.boundingRect(with: CGSize(width: 100_000, height: 100_000),
                               options: [.usesLineFragmentOrigin, .usesFontLeading])
        return CGSize(width: ceil(r.width), height: ceil(r.height))
    }

    static func textPadding(_ a: Annotation, scale k: CGFloat) -> CGSize {
        CGSize(width: a.fontSize * k * 0.35, height: a.fontSize * k * 0.18)
    }

    /// Automatic background: dark behind light text, white behind dark text.
    static func autoTextBackground(for a: Annotation) -> RGBA {
        a.color.luminance > 0.65 ? RGBA(r: 0.1, g: 0.1, b: 0.1) : RGBA(r: 1, g: 1, b: 1)
    }

    static func textBackgroundColor(for a: Annotation) -> RGBA {
        let base = a.textBackgroundColor ?? autoTextBackground(for: a)
        return base.withAlpha(base.a * a.textBackgroundOpacity)
    }

    static func drawText(_ a: Annotation, origin: CGPoint, string: String, scale k: CGFloat, in ctx: CGContext) {
        let attrs = textAttributes(a, scale: k)
        let size = textSize(string, attributes: attrs)
        if a.textBackground && a.textBackgroundOpacity > 0 {
            let pad = textPadding(a, scale: k)
            let bg = CGRect(origin: origin, size: size).insetBy(dx: -pad.width, dy: -pad.height)
            ctx.setFillColor(textBackgroundColor(for: a).cgColor)
            ctx.addPath(roundedPath(bg, radius: a.fontSize * k * 0.25))
            ctx.fillPath()
        }
        drawString(NSAttributedString(string: string, attributes: attrs),
                   in: CGRect(origin: origin, size: size), ctx: ctx)
    }

    static func drawString(_ s: NSAttributedString, in rect: CGRect, ctx: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        s.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: Badge

    static func badgeRadius(_ a: Annotation, scale k: CGFloat) -> CGFloat { a.fontSize * k * 0.85 }

    static func drawBadge(_ a: Annotation, center: CGPoint, number: Int, scale k: CGFloat, in ctx: CGContext) {
        let r = badgeRadius(a, scale: k)
        let circle = CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)
        let m = hypot(ctx.ctm.a, ctx.ctm.b)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1.5 * k * m), blur: 4 * k * m,
                      color: CGColor(gray: 0, alpha: 0.35))
        ctx.setFillColor(a.color.withAlpha(1).cgColor)
        ctx.fillEllipse(in: circle)
        ctx.restoreGState()

        ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
        ctx.setLineWidth(max(1, r * 0.12))
        ctx.strokeEllipse(in: circle.insetBy(dx: r * 0.06, dy: r * 0.06))

        let textColor: NSColor = a.color.luminance > 0.7 ? .black : .white
        let font = NSFont.systemFont(ofSize: r * (number >= 10 ? 0.95 : 1.15), weight: .bold)
        let s = NSAttributedString(string: "\(number)", attributes: [.font: font, .foregroundColor: textColor])
        let size = textSize("\(number)", attributes: [.font: font])
        drawString(s, in: CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                                 width: size.width, height: size.height), ctx: ctx)
    }

    // MARK: Magnifier

    static func drawMagnifier(_ a: Annotation, source: CGPoint, target: CGPoint, radius: CGFloat,
                              scene: RenderScene, in ctx: CGContext) {
        let k = scene.scale
        let z = max(1, a.zoomFactor)
        let sourceRadius = radius / z
        let lw = a.lineWidth * k

        // Line between the source area and the bubble.
        let d = target - source
        if d.length > radius + sourceRadius {
            let u = d.normalized
            ctx.setLineWidth(max(1, lw * 0.5))
            ctx.move(to: source + u * sourceRadius)
            ctx.addLine(to: target - u * radius)
            ctx.strokePath()
        }
        ctx.setLineWidth(max(1, lw * 0.6))
        ctx.strokeEllipse(in: CGRect(x: source.x - sourceRadius, y: source.y - sourceRadius,
                                     width: 2 * sourceRadius, height: 2 * sourceRadius))

        let bubble = CGRect(x: target.x - radius, y: target.y - radius, width: 2 * radius, height: 2 * radius)
        let m = hypot(ctx.ctm.a, ctx.ctm.b)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4 * k * m), blur: 14 * k * m,
                      color: CGColor(gray: 0, alpha: 0.4))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fillEllipse(in: bubble)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addEllipse(in: bubble)
        ctx.clip()
        ctx.translateBy(x: target.x - source.x * z, y: target.y - source.y * z)
        ctx.scaleBy(x: z, y: z)
        drawBase(scene, in: ctx)
        ctx.restoreGState()

        ctx.setLineWidth(lw)
        ctx.strokeEllipse(in: bubble)
    }
}

// MARK: - Selection: hit testing and bounds

@MainActor
extension Annotation {
    /// Approximate bounds (for the selection outline).
    func bounds(scale k: CGFloat) -> CGRect {
        let lw = lineWidth * k
        switch kind {
        case let .arrow(s, e, c):
            var pts = [s, e]
            if let c { pts.append(c) }
            let xs = pts.map(\.x), ys = pts.map(\.y)
            return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
                .insetBy(dx: -lw * 2, dy: -lw * 2)
        case let .rectangle(r), let .ellipse(r):
            return r.standardized.insetBy(dx: -lw / 2, dy: -lw / 2)
        case let .redact(r), let .spotlight(r):
            return r.standardized
        case let .highlighter(y, x0, x1):
            return Renderer.highlighterRect(y: y, x0: x0, x1: x1, height: lw)
        case let .pen(pts):
            guard !pts.isEmpty else { return .null }
            let xs = pts.map(\.x), ys = pts.map(\.y)
            return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
                .insetBy(dx: -lw / 2, dy: -lw / 2)
        case let .text(o, s):
            let size = Renderer.textSize(s, attributes: Renderer.textAttributes(self, scale: k))
            let r = CGRect(origin: o, size: size)
            if textBackground {
                let pad = Renderer.textPadding(self, scale: k)
                return r.insetBy(dx: -pad.width, dy: -pad.height)
            }
            return r
        case let .badge(c, _):
            let r = Renderer.badgeRadius(self, scale: k)
            return CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
        case let .magnifier(_, t, r):
            return CGRect(x: t.x - r, y: t.y - r, width: 2 * r, height: 2 * r)
        }
    }

    /// `tolerance` is in image pixels.
    func hitTest(_ p: CGPoint, tolerance t: CGFloat, scale k: CGFloat) -> Bool {
        let lw = lineWidth * k
        switch kind {
        case let .arrow(s, e, c):
            let pts = c.map { Geo.quadPoints(s, $0, e) } ?? [s, e]
            return Geo.distance(p, toPolyline: pts) <= t + lw * 1.5
        case let .rectangle(r):
            let d = t + lw / 2
            let rs = r.standardized
            return rs.insetBy(dx: -d, dy: -d).contains(p) && !rs.insetBy(dx: d, dy: d).contains(p)
        case let .ellipse(r):
            let rs = r.standardized
            let rx = max(rs.width / 2, 1), ry = max(rs.height / 2, 1)
            let dx = (p.x - rs.midX) / rx, dy = (p.y - rs.midY) / ry
            let v = sqrt(dx * dx + dy * dy)
            return abs(v - 1) * min(rx, ry) <= t + lw / 2
        case let .pen(pts):
            return Geo.distance(p, toPolyline: pts) <= t + lw / 2
        case let .magnifier(s, target, r):
            return p.distance(to: target) <= r + t || p.distance(to: s) <= r / max(1, zoomFactor) + t
        default:
            return bounds(scale: k).insetBy(dx: -t, dy: -t).contains(p)
        }
    }
}
