import AppKit
import CoreImage

/// Core Image effects (blur, pixelation) and image processing helpers.
@MainActor
enum Effects {
    static let ciContext = CIContext(options: [.cacheIntermediates: false])
    private static var cache: [String: CGImage] = [:]

    /// Returns the `rect` area (pixels, top-left origin) of the image, blurred or pixelated.
    static func redacted(image: CGImage, rect: CGRect, mode: RedactMode, intensity: CGFloat) -> CGImage? {
        guard mode != .solid, rect.width >= 1, rect.height >= 1 else { return nil }
        let key = "\(ObjectIdentifier(image).hashValue)|\(rect.minX),\(rect.minY),\(rect.width),\(rect.height)|\(mode.rawValue)|\(intensity)"
        if let cached = cache[key] { return cached }

        if mode == .pixelate {
            let result = pixelated(image: image, rect: rect, block: max(6, intensity * 2.2))
            if let result {
                if cache.count > 80 { cache.removeAll() }
                cache[key] = result
            }
            return result
        }

        let height = CGFloat(image.height)
        // Core Image has its origin at the bottom left.
        let ciRect = CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
        let input = CIImage(cgImage: image).clampedToExtent()

        let output: CIImage
        switch mode {
        case .blur:
            output = input.applyingGaussianBlur(sigma: Double(max(3, intensity * 1.6)))
        case .pixelate, .solid:
            return nil
        }

        let space = colorSpace(for: image)
        guard let result = ciContext.createCGImage(output.cropped(to: ciRect), from: ciRect,
                                                   format: .RGBA8, colorSpace: space) else { return nil }
        if cache.count > 80 { cache.removeAll() }
        cache[key] = result
        return result
    }

    /// Clean pixelation: each block is the *average* colour of the pixels it covers (CIPixellate
    /// samples a single pixel, which looks noisy with small blocks), and the block size is adjusted
    /// so the blocks divide the area exactly (no cut-off blocks along the right and bottom edges).
    static func pixelated(image: CGImage, rect: CGRect, block: CGFloat) -> CGImage? {
        let r = rect.integral
        guard r.width >= 1, r.height >= 1, let piece = image.cropping(to: r) else { return nil }
        let w = Int(r.width), h = Int(r.height)
        let cols = max(1, Int((r.width / block).rounded()))
        let rows = max(1, Int((r.height / block).rounded()))
        let space = colorSpace(for: image)
        let info = CGImageAlphaInfo.premultipliedLast.rawValue

        // 1. Shrink to one pixel per block, averaging (high-quality downsampling).
        guard let small = CGContext(data: nil, width: cols, height: rows, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: space, bitmapInfo: info) else { return nil }
        small.interpolationQuality = .high
        small.draw(piece, in: CGRect(x: 0, y: 0, width: cols, height: rows))
        guard let blocks = small.makeImage() else { return nil }

        // 2. Blow it back up with no smoothing: crisp, evenly sized squares.
        guard let big = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: info) else { return nil }
        big.interpolationQuality = .none
        big.draw(blocks, in: CGRect(x: 0, y: 0, width: w, height: h))
        return big.makeImage()
    }

    static func colorSpace(for image: CGImage) -> CGColorSpace {
        if let cs = image.colorSpace, cs.model == .rgb { return cs }
        return CGColorSpace(name: CGColorSpace.sRGB)!
    }

    /// True when the image has an alpha channel that is actually used.
    static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: return true
        }
    }

    /// Bounding box of the (nearly) opaque pixels. A window screenshot (⇧⌘4, then Space)
    /// comes with a wide transparent margin holding the window's drop shadow: this finds
    /// the window itself. Returns nil when the image has no transparent margin.
    static func opaqueBounds(for image: CGImage, alphaThreshold: UInt8 = 250) -> CGRect? {
        guard hasAlpha(image) else { return nil }
        let w = image.width, h = image.height
        guard w > 2, h > 2 else { return nil }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        var pixels = [UInt8](repeating: 0, count: w * h * 4)

        return pixels.withUnsafeMutableBytes { buffer -> CGRect? in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let p = buffer.bindMemory(to: UInt8.self)
            func opaque(_ x: Int, _ y: Int) -> Bool { p[(y * w + x) * 4 + 3] >= alphaThreshold }

            var top = 0
            while top < h && !(0..<w).contains(where: { opaque($0, top) }) { top += 1 }
            guard top < h else { return nil }            // fully transparent
            var bottom = h - 1
            while bottom > top && !(0..<w).contains(where: { opaque($0, bottom) }) { bottom -= 1 }
            var left = 0
            while left < w - 1 && !(top...bottom).contains(where: { opaque(left, $0) }) { left += 1 }
            var right = w - 1
            while right > left && !(top...bottom).contains(where: { opaque(right, $0) }) { right -= 1 }

            let r = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
            // Ignore tiny differences (anti-aliased edges): only a real margin counts.
            let margin = max(left, top, w - 1 - right, h - 1 - bottom)
            return margin >= 4 ? r : nil
        }
    }

    /// Finds uniform-colour bands along the edges and returns the useful rectangle.
    static func trimRect(for image: CGImage, tolerance: Int = 10) -> CGRect? {
        let w = image.width, h = image.height
        guard w > 2, h > 2 else { return nil }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        var pixels = [UInt8](repeating: 0, count: w * h * 4)

        return pixels.withUnsafeMutableBytes { buffer -> CGRect? in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let p = buffer.bindMemory(to: UInt8.self)

            // Row 0 in memory is the top of the image.
            let ref = (Int(p[0]), Int(p[1]), Int(p[2]), Int(p[3]))
            func same(_ x: Int, _ y: Int) -> Bool {
                let i = (y * w + x) * 4
                return abs(Int(p[i]) - ref.0) <= tolerance && abs(Int(p[i + 1]) - ref.1) <= tolerance
                    && abs(Int(p[i + 2]) - ref.2) <= tolerance && abs(Int(p[i + 3]) - ref.3) <= tolerance
            }
            func rowUniform(_ y: Int) -> Bool { (0..<w).allSatisfy { same($0, y) } }
            func colUniform(_ x: Int, _ y0: Int, _ y1: Int) -> Bool { (y0...y1).allSatisfy { same(x, $0) } }

            var top = 0
            while top < h - 1 && rowUniform(top) { top += 1 }
            var bottom = h - 1
            while bottom > top && rowUniform(bottom) { bottom -= 1 }
            var left = 0
            while left < w - 1 && colUniform(left, top, bottom) { left += 1 }
            var right = w - 1
            while right > left && colUniform(right, top, bottom) { right -= 1 }

            if top >= bottom || left >= right { return nil }
            return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        }
    }
}
