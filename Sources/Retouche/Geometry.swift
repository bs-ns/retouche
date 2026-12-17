import CoreGraphics
import Foundation

// Small geometry helpers used throughout the app.

extension CGPoint {
    static func + (l: CGPoint, r: CGPoint) -> CGPoint { CGPoint(x: l.x + r.x, y: l.y + r.y) }
    static func - (l: CGPoint, r: CGPoint) -> CGPoint { CGPoint(x: l.x - r.x, y: l.y - r.y) }
    static func * (p: CGPoint, s: CGFloat) -> CGPoint { CGPoint(x: p.x * s, y: p.y * s) }

    func offset(_ d: CGSize) -> CGPoint { CGPoint(x: x + d.width, y: y + d.height) }
    func distance(to p: CGPoint) -> CGFloat { hypot(p.x - x, p.y - y) }
    var length: CGFloat { hypot(x, y) }

    var normalized: CGPoint {
        let l = length
        return l > 0 ? CGPoint(x: x / l, y: y / l) : .zero
    }

    static func midpoint(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }
}

extension CGRect {
    init(from a: CGPoint, to b: CGPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    var center: CGPoint { CGPoint(x: midX, y: midY) }

    func offset(_ d: CGSize) -> CGRect { offsetBy(dx: d.width, dy: d.height) }

    /// Corners in order: top-left, top-right, bottom-right, bottom-left (top-left origin).
    var corners: [CGPoint] {
        let r = standardized
        return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
    }
}

enum Geo {
    /// Distance from a point to a segment.
    static func distance(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let ab = b - a
        let len2 = ab.x * ab.x + ab.y * ab.y
        if len2 == 0 { return p.distance(to: a) }
        var t = ((p.x - a.x) * ab.x + (p.y - a.y) * ab.y) / len2
        t = max(0, min(1, t))
        return p.distance(to: a + ab * t)
    }

    /// Distance from a point to a polyline.
    static func distance(_ p: CGPoint, toPolyline pts: [CGPoint]) -> CGFloat {
        guard let first = pts.first else { return .infinity }
        if pts.count == 1 { return p.distance(to: first) }
        var best = CGFloat.infinity
        for i in 0..<(pts.count - 1) {
            best = min(best, distance(p, toSegment: pts[i], pts[i + 1]))
        }
        return best
    }

    /// Samples a quadratic Bézier curve.
    static func quadPoints(_ a: CGPoint, _ c: CGPoint, _ b: CGPoint, steps: Int = 24) -> [CGPoint] {
        (0...steps).map { i in
            let t = CGFloat(i) / CGFloat(steps)
            let u = 1 - t
            return CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * b.x,
                           y: u * u * a.y + 2 * u * t * c.y + t * t * b.y)
        }
    }

    /// Constrains a vector to multiples of 45°.
    static func snap45(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let d = b - a
        let angle = atan2(d.y, d.x)
        let step = CGFloat.pi / 4
        let snapped = (angle / step).rounded() * step
        let l = d.length
        return CGPoint(x: a.x + cos(snapped) * l, y: a.y + sin(snapped) * l)
    }

    /// Square rectangle (Shift held) from an anchor point.
    static func squareRect(from a: CGPoint, to b: CGPoint) -> CGRect {
        let side = max(abs(b.x - a.x), abs(b.y - a.y))
        let x = b.x >= a.x ? a.x : a.x - side
        let y = b.y >= a.y ? a.y : a.y - side
        return CGRect(x: x, y: y, width: side, height: side)
    }

    /// Rectangle with a fixed width/height ratio.
    static func rect(from a: CGPoint, to b: CGPoint, ratio: CGFloat?) -> CGRect {
        guard let ratio, ratio > 0 else { return CGRect(from: a, to: b) }
        var w = b.x - a.x
        var h = b.y - a.y
        if abs(w) / ratio > abs(h) {
            h = (h < 0 ? -1 : 1) * abs(w) / ratio
        } else {
            w = (w < 0 ? -1 : 1) * abs(h) * ratio
        }
        return CGRect(from: a, to: CGPoint(x: a.x + w, y: a.y + h))
    }
}
