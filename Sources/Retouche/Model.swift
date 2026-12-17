import AppKit

// MARK: - Color

struct RGBA: Equatable, Hashable, Codable {
    var r: CGFloat
    var g: CGFloat
    var b: CGFloat
    var a: CGFloat

    init(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(_ color: NSColor) {
        let c = color.usingColorSpace(.sRGB) ?? .black
        r = c.redComponent; g = c.greenComponent; b = c.blueComponent; a = c.alphaComponent
    }

    init(hex: UInt32, alpha: CGFloat = 1) {
        r = CGFloat((hex >> 16) & 0xFF) / 255
        g = CGFloat((hex >> 8) & 0xFF) / 255
        b = CGFloat(hex & 0xFF) / 255
        a = alpha
    }

    var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var luminance: CGFloat { 0.299 * r + 0.587 * g + 0.114 * b }

    func withAlpha(_ alpha: CGFloat) -> RGBA { RGBA(r: r, g: g, b: b, a: alpha) }
    func sameHue(_ o: RGBA) -> Bool { abs(r - o.r) < 0.01 && abs(g - o.g) < 0.01 && abs(b - o.b) < 0.01 }

    static let red = RGBA(hex: 0xFF3B30)
    static let orange = RGBA(hex: 0xFF9500)
    static let yellow = RGBA(hex: 0xFFD60A)
    static let green = RGBA(hex: 0x34C759)
    static let blue = RGBA(hex: 0x007AFF)
    static let purple = RGBA(hex: 0xAF52DE)
    static let black = RGBA(r: 0, g: 0, b: 0)
    static let white = RGBA(r: 1, g: 1, b: 1)

    static let palette: [RGBA] = [.red, .orange, .yellow, .green, .blue, .purple, .black, .white]
}

// MARK: - Tools

enum Tool: String, CaseIterable, Identifiable {
    case select, crop, arrow, rectangle, ellipse, highlighter, pen, text, badge, redact, spotlight, magnifier

    var id: String { rawValue }

    var label: String {
        switch self {
        case .select: return tr("Select", "Sélection")
        case .crop: return tr("Crop", "Rogner")
        case .arrow: return tr("Arrow", "Flèche")
        case .rectangle: return tr("Rectangle", "Rectangle")
        case .ellipse: return tr("Ellipse", "Ellipse")
        case .highlighter: return tr("Highlighter", "Surligneur")
        case .pen: return tr("Pen", "Crayon")
        case .text: return tr("Text", "Texte")
        case .badge: return tr("Numbered badge", "Pastille numérotée")
        case .redact: return tr("Redact (blur, pixelate, solid)", "Masquer (flou, pixels, opaque)")
        case .spotlight: return tr("Spotlight", "Projecteur")
        case .magnifier: return tr("Magnifier", "Loupe")
        }
    }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .crop: return "crop"
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .highlighter: return "highlighter"
        case .pen: return "pencil.tip"
        case .text: return "textformat"
        case .badge: return "1.circle.fill"
        case .redact: return "eye.slash"
        case .spotlight: return "flashlight.on.fill"
        case .magnifier: return "plus.magnifyingglass"
        }
    }

    /// Single-key shortcut (no modifier), active when the canvas has focus.
    var shortcut: Character {
        switch self {
        case .select: return "v"
        case .crop: return "c"
        case .arrow: return "a"
        case .rectangle: return "r"
        case .ellipse: return "e"
        case .highlighter: return "h"
        case .pen: return "p"
        case .text: return "t"
        case .badge: return "n"
        case .redact: return "b"
        case .spotlight: return "s"
        case .magnifier: return "m"
        }
    }
}

enum RedactMode: String, CaseIterable, Identifiable, Codable {
    case pixelate, blur, solid
    var id: String { rawValue }
    var label: String {
        switch self {
        case .pixelate: return tr("Pixelate", "Pixeliser")
        case .blur: return tr("Blur", "Flouter")
        case .solid: return tr("Solid", "Opaque")
        }
    }
}

// MARK: - Tool style (remembered per tool)

struct ToolStyle: Equatable, Codable {
    var color: RGBA
    var lineWidth: CGFloat          // in points (multiplied by the image scale)
    var fontSize: CGFloat = 20      // text and badges, in points
    var redactMode: RedactMode = .pixelate
    var textBackground: Bool = false
    var curved: Bool = false        // arrows
    var zoomFactor: CGFloat = 2.5   // magnifier
    var textBackgroundColor: RGBA? = nil      // nil = automatic, contrasting with the text colour
    var textBackgroundOpacity: CGFloat = 0.9  // 0 = fully transparent

    static func defaults(for tool: Tool) -> ToolStyle {
        switch tool {
        case .arrow: return ToolStyle(color: .red, lineWidth: 4)
        case .rectangle, .ellipse: return ToolStyle(color: .red, lineWidth: 3)
        case .pen: return ToolStyle(color: .red, lineWidth: 3)
        case .highlighter: return ToolStyle(color: .yellow, lineWidth: 18)
        case .text: return ToolStyle(color: .red, lineWidth: 2, fontSize: 22, textBackground: true)
        case .badge: return ToolStyle(color: .red, lineWidth: 2, fontSize: 16)
        case .redact: return ToolStyle(color: .black, lineWidth: 10, redactMode: .pixelate)
        case .spotlight: return ToolStyle(color: RGBA.black.withAlpha(0.6), lineWidth: 2)
        case .magnifier: return ToolStyle(color: .red, lineWidth: 3, zoomFactor: 2.5)
        case .select, .crop: return ToolStyle(color: .red, lineWidth: 3)
        }
    }

    static var allDefaults: [Tool: ToolStyle] {
        Dictionary(uniqueKeysWithValues: Tool.allCases.map { ($0, defaults(for: $0)) })
    }
}

// MARK: - Annotation

/// All coordinates are in image pixels, origin at the top left.
struct Annotation: Identifiable, Equatable {
    enum Kind: Equatable {
        case arrow(start: CGPoint, end: CGPoint, control: CGPoint?)
        case rectangle(CGRect)
        case ellipse(CGRect)
        case highlighter(y: CGFloat, x0: CGFloat, x1: CGFloat)
        case pen([CGPoint])
        case text(origin: CGPoint, string: String)
        case badge(center: CGPoint, number: Int)
        case redact(CGRect)
        case spotlight(CGRect)
        case magnifier(source: CGPoint, target: CGPoint, radius: CGFloat)
    }

    var id = UUID()
    var kind: Kind
    var color: RGBA
    var lineWidth: CGFloat
    var fontSize: CGFloat
    var redactMode: RedactMode
    var textBackground: Bool
    var zoomFactor: CGFloat
    var textBackgroundColor: RGBA?
    var textBackgroundOpacity: CGFloat

    init(kind: Kind, style: ToolStyle) {
        self.kind = kind
        color = style.color
        lineWidth = style.lineWidth
        fontSize = style.fontSize
        redactMode = style.redactMode
        textBackground = style.textBackground
        zoomFactor = style.zoomFactor
        textBackgroundColor = style.textBackgroundColor
        textBackgroundOpacity = style.textBackgroundOpacity
    }

    var tool: Tool {
        switch kind {
        case .arrow: return .arrow
        case .rectangle: return .rectangle
        case .ellipse: return .ellipse
        case .highlighter: return .highlighter
        case .pen: return .pen
        case .text: return .text
        case .badge: return .badge
        case .redact: return .redact
        case .spotlight: return .spotlight
        case .magnifier: return .magnifier
        }
    }

    var style: ToolStyle {
        var s = ToolStyle(color: color, lineWidth: lineWidth, fontSize: fontSize,
                          redactMode: redactMode, textBackground: textBackground, zoomFactor: zoomFactor)
        s.textBackgroundColor = textBackgroundColor
        s.textBackgroundOpacity = textBackgroundOpacity
        if case .arrow(_, _, let c) = kind { s.curved = c != nil }
        return s
    }

    mutating func apply(_ s: ToolStyle) {
        color = s.color
        lineWidth = s.lineWidth
        fontSize = s.fontSize
        redactMode = s.redactMode
        textBackground = s.textBackground
        zoomFactor = s.zoomFactor
        textBackgroundColor = s.textBackgroundColor
        textBackgroundOpacity = s.textBackgroundOpacity
    }

    /// Geometric translation (crop, stitching): everything moves.
    func translated(by d: CGSize) -> Annotation {
        var a = self
        switch kind {
        case let .arrow(s, e, c): a.kind = .arrow(start: s.offset(d), end: e.offset(d), control: c?.offset(d))
        case let .rectangle(r): a.kind = .rectangle(r.offset(d))
        case let .ellipse(r): a.kind = .ellipse(r.offset(d))
        case let .highlighter(y, x0, x1): a.kind = .highlighter(y: y + d.height, x0: x0 + d.width, x1: x1 + d.width)
        case let .pen(pts): a.kind = .pen(pts.map { $0.offset(d) })
        case let .text(o, s): a.kind = .text(origin: o.offset(d), string: s)
        case let .badge(c, n): a.kind = .badge(center: c.offset(d), number: n)
        case let .redact(r): a.kind = .redact(r.offset(d))
        case let .spotlight(r): a.kind = .spotlight(r.offset(d))
        case let .magnifier(s, t, r): a.kind = .magnifier(source: s.offset(d), target: t.offset(d), radius: r)
        }
        return a
    }

    /// Mouse move: for the magnifier only the bubble moves (the source has its own handle).
    func moved(by d: CGSize) -> Annotation {
        if case let .magnifier(s, t, r) = kind {
            var a = self
            a.kind = .magnifier(source: s, target: t.offset(d), radius: r)
            return a
        }
        return translated(by: d)
    }
}

// MARK: - Edit handles

enum HandleID: Equatable {
    case corner(Int)   // 0 top-left, 1 top-right, 2 bottom-right, 3 bottom-left
    case start, end, control
    case source, radius
}

struct Handle {
    var id: HandleID
    var point: CGPoint
}

extension Annotation {
    func handles() -> [Handle] {
        switch kind {
        case let .arrow(s, e, c):
            return [Handle(id: .start, point: s), Handle(id: .end, point: e),
                    Handle(id: .control, point: c ?? CGPoint.midpoint(s, e))]
        case let .rectangle(r), let .ellipse(r), let .redact(r), let .spotlight(r):
            return r.corners.enumerated().map { Handle(id: .corner($0.offset), point: $0.element) }
        case let .highlighter(y, x0, x1):
            return [Handle(id: .start, point: CGPoint(x: x0, y: y)), Handle(id: .end, point: CGPoint(x: x1, y: y))]
        case let .magnifier(s, t, r):
            return [Handle(id: .source, point: s), Handle(id: .radius, point: CGPoint(x: t.x + r, y: t.y))]
        case .pen, .text, .badge:
            return []
        }
    }

    func movingHandle(_ h: HandleID, to p: CGPoint, constrain: Bool, scale k: CGFloat) -> Annotation {
        var a = self
        switch (kind, h) {
        case let (.arrow(_, e, c), .start):
            a.kind = .arrow(start: constrain ? Geo.snap45(from: e, to: p) : p, end: e, control: c)
        case let (.arrow(s, _, c), .end):
            a.kind = .arrow(start: s, end: constrain ? Geo.snap45(from: s, to: p) : p, control: c)
        case let (.arrow(s, e, _), .control):
            // Dragging back near the midpoint makes the arrow straight again.
            let straight = p.distance(to: CGPoint.midpoint(s, e)) < 4 * k
            a.kind = .arrow(start: s, end: e, control: straight ? nil : p)
        case let (.rectangle(r), .corner(i)):
            a.kind = .rectangle(Annotation.resize(r, corner: i, to: p, square: constrain))
        case let (.ellipse(r), .corner(i)):
            a.kind = .ellipse(Annotation.resize(r, corner: i, to: p, square: constrain))
        case let (.redact(r), .corner(i)):
            a.kind = .redact(Annotation.resize(r, corner: i, to: p, square: constrain))
        case let (.spotlight(r), .corner(i)):
            a.kind = .spotlight(Annotation.resize(r, corner: i, to: p, square: constrain))
        case let (.highlighter(y, _, x1), .start):
            a.kind = .highlighter(y: y, x0: p.x, x1: x1)
        case let (.highlighter(y, x0, _), .end):
            a.kind = .highlighter(y: y, x0: x0, x1: p.x)
        case let (.magnifier(_, t, r), .source):
            a.kind = .magnifier(source: p, target: t, radius: r)
        case let (.magnifier(s, t, _), .radius):
            a.kind = .magnifier(source: s, target: t, radius: max(20 * k, p.distance(to: t)))
        default:
            break
        }
        return a
    }

    static func resize(_ r: CGRect, corner i: Int, to p: CGPoint, square: Bool) -> CGRect {
        let fixed = r.corners[(i + 2) % 4]
        return square ? Geo.squareRect(from: fixed, to: p) : CGRect(from: fixed, to: p)
    }

    /// An annotation that is too small (a plain click) is discarded on creation.
    func isMeaningful(scale k: CGFloat) -> Bool {
        let minSize = 3 * k
        switch kind {
        case let .arrow(s, e, _): return s.distance(to: e) >= minSize
        case let .rectangle(r), let .ellipse(r), let .redact(r), let .spotlight(r):
            return r.width >= minSize && r.height >= minSize
        case let .highlighter(_, x0, x1): return abs(x1 - x0) >= minSize
        case let .pen(pts): return pts.count >= 2
        case let .text(_, s): return !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .badge, .magnifier: return true
        }
    }
}

// MARK: - Frame (export beautification)

struct FrameStyle: Equatable, Codable {
    var enabled = false
    var padding: CGFloat = 40         // points
    var background = RGBA(hex: 0xDDE3EA)
    var transparent = false           // PNG keeps it; JPEG flattens onto white
    var cornerRadius: CGFloat = 10    // points
    var shadow = true
    var borderWidth: CGFloat = 0      // points
    var borderColor = RGBA(hex: 0x8E8E93)

    static let backgrounds: [RGBA] = [
        RGBA(hex: 0xDDE3EA), RGBA(hex: 0xFFFFFF), RGBA(hex: 0x1C1C1E),
        RGBA(hex: 0xEE0000), RGBA(hex: 0x2B6CB0), RGBA(hex: 0x38A169), RGBA(hex: 0xF6E05E)
    ]
}

enum AspectPreset: String, CaseIterable, Identifiable {
    case free, r16x9, r4x3, r3x2, r1x1
    var id: String { rawValue }
    var label: String {
        switch self {
        case .free: return tr("Free", "Libre")
        case .r16x9: return "16:9"
        case .r4x3: return "4:3"
        case .r3x2: return "3:2"
        case .r1x1: return "1:1"
        }
    }
    var ratio: CGFloat? {
        switch self {
        case .free: return nil
        case .r16x9: return 16.0 / 9.0
        case .r4x3: return 4.0 / 3.0
        case .r3x2: return 3.0 / 2.0
        case .r1x1: return 1
        }
    }
}

// MARK: - Sensitive information detection

enum SensitiveCategory: String, CaseIterable, Identifiable {
    case secret, email, url, mac, ipv6, ipv4, uuid, hostname, longToken
    var id: String { rawValue }
    var label: String {
        switch self {
        case .secret: return tr("Token / secret", "Jeton / secret")
        case .email: return tr("Email address", "Adresse e-mail")
        case .url: return "URL"
        case .mac: return tr("MAC address", "Adresse MAC")
        case .ipv6: return tr("IPv6 address", "Adresse IPv6")
        case .ipv4: return tr("IPv4 address", "Adresse IPv4")
        case .uuid: return "UUID"
        case .hostname: return tr("Hostname / FQDN", "Nom d'hôte / FQDN")
        case .longToken: return tr("Long string (key?)", "Chaîne longue (clé ?)")
        }
    }
}

struct SensitiveFinding: Identifiable, Equatable {
    var id = UUID()
    var category: SensitiveCategory
    var text: String
    var rect: CGRect
    var include = true
}

struct FindingsSheetModel: Identifiable {
    var id = UUID()
    var findings: [SensitiveFinding]
}

// MARK: - Snapshot for undo / redo

struct Snapshot {
    var image: CGImage?
    var scale: CGFloat
    var annotations: [Annotation]
}

// MARK: - Tolerant decoding of saved settings
// Every field falls back to its default, so settings saved by an older version still load
// after a field is added.

extension ToolStyle {
    init(from decoder: Decoder) throws {
        self = ToolStyle(color: .red, lineWidth: 3)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        color = try c.decodeIfPresent(RGBA.self, forKey: .color) ?? color
        lineWidth = try c.decodeIfPresent(CGFloat.self, forKey: .lineWidth) ?? lineWidth
        fontSize = try c.decodeIfPresent(CGFloat.self, forKey: .fontSize) ?? fontSize
        redactMode = try c.decodeIfPresent(RedactMode.self, forKey: .redactMode) ?? redactMode
        textBackground = try c.decodeIfPresent(Bool.self, forKey: .textBackground) ?? textBackground
        curved = try c.decodeIfPresent(Bool.self, forKey: .curved) ?? curved
        zoomFactor = try c.decodeIfPresent(CGFloat.self, forKey: .zoomFactor) ?? zoomFactor
        textBackgroundColor = try c.decodeIfPresent(RGBA.self, forKey: .textBackgroundColor)
        textBackgroundOpacity = try c.decodeIfPresent(CGFloat.self, forKey: .textBackgroundOpacity) ?? textBackgroundOpacity
    }
}

extension FrameStyle {
    init(from decoder: Decoder) throws {
        self = FrameStyle()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        padding = try c.decodeIfPresent(CGFloat.self, forKey: .padding) ?? padding
        background = try c.decodeIfPresent(RGBA.self, forKey: .background) ?? background
        transparent = try c.decodeIfPresent(Bool.self, forKey: .transparent) ?? transparent
        cornerRadius = try c.decodeIfPresent(CGFloat.self, forKey: .cornerRadius) ?? cornerRadius
        shadow = try c.decodeIfPresent(Bool.self, forKey: .shadow) ?? shadow
        borderWidth = try c.decodeIfPresent(CGFloat.self, forKey: .borderWidth) ?? borderWidth
        borderColor = try c.decodeIfPresent(RGBA.self, forKey: .borderColor) ?? borderColor
    }
}
