import AppKit
import ImageIO
import UniformTypeIdentifiers

// MARK: - Image loading

enum ImageLoader {
    /// Returns the full-resolution CGImage and its scale (2 for a Retina capture).
    static func cgImage(from ns: NSImage) -> (CGImage, CGFloat)? {
        var best: NSBitmapImageRep?
        for rep in ns.representations {
            if let b = rep as? NSBitmapImageRep, b.pixelsWide > (best?.pixelsWide ?? 0) { best = b }
        }
        if let b = best, let cg = b.cgImage {
            return (cg, normalizedScale(CGFloat(b.pixelsWide), ns.size.width))
        }
        var rect = CGRect(origin: .zero, size: ns.size)
        if let cg = ns.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
            return (cg, normalizedScale(CGFloat(cg.width), ns.size.width))
        }
        return nil
    }

    static func normalizedScale(_ pixels: CGFloat, _ points: CGFloat) -> CGFloat {
        guard points > 0 else { return 1 }
        let s = (pixels / points * 2).rounded() / 2
        return min(max(s, 1), 4)
    }

    static func load(url: URL) -> (CGImage, CGFloat)? {
        guard let img = NSImage(contentsOf: url) else { return nil }
        return cgImage(from: img)
    }

    static func read(from pb: NSPasteboard) -> (CGImage, CGFloat)? {
        if let urls = pb.readObjects(forClasses: [NSURL.self],
                                     options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first {
            // A file copied in the Finder: we don't want its icon.
            return load(url: url)
        }
        guard let img = NSImage(pasteboard: pb) else { return nil }
        return cgImage(from: img)
    }

    static func pasteboardHasImage(_ pb: NSPasteboard = .general) -> Bool {
        pb.canReadObject(forClasses: [NSImage.self], options: nil)
    }
}

// MARK: - Export

@MainActor
enum Exporter {
    static func makeContext(size: CGSize, colorSpace: CGColorSpace) -> CGContext? {
        let w = max(1, Int(size.width.rounded())), h = max(1, Int(size.height.rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ?? CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        return ctx
    }

    /// Final flattened image (frame + annotations).
    static func render(_ doc: EditorDocument) -> CGImage? {
        guard let scene = doc.scene(), let ctx = makeContext(size: scene.size,
                                                             colorSpace: Effects.colorSpace(for: scene.image))
        else { return nil }
        Renderer.draw(scene, in: ctx)
        return ctx.makeImage()
    }

    static func data(_ image: CGImage, type: UTType, scale: CGFloat) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, type.identifier as CFString, 1, nil) else { return nil }
        var props: [CFString: Any] = [
            kCGImagePropertyDPIWidth: 72 * scale,
            kCGImagePropertyDPIHeight: 72 * scale
        ]
        var img = image
        if type == .jpeg {
            props[kCGImageDestinationLossyCompressionQuality] = 0.9
            img = flattened(image) ?? image
        }
        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    /// Removes transparency (for JPEG).
    static func flattened(_ image: CGImage) -> CGImage? {
        let size = CGSize(width: image.width, height: image.height)
        guard let ctx = makeContext(size: size, colorSpace: Effects.colorSpace(for: image)) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        Renderer.drawImage(image, in: CGRect(origin: .zero, size: size), ctx: ctx)
        return ctx.makeImage()
    }

    static func copyToPasteboard(_ image: CGImage, scale: CGFloat) -> Bool {
        guard let png = data(image, type: .png, scale: scale) else { return false }
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        if let tiff = rep.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        let pb = NSPasteboard.general
        pb.clearContents()
        return pb.writeObjects([item])
    }

    static func timestamp() -> String {
        let f = DateFormatter()
        f.dateFormat = tr("yyyy-MM-dd 'at' HH.mm.ss", "yyyy-MM-dd 'à' HH.mm.ss")
        return f.string(from: Date())
    }

    /// Temporary file for drag and drop into another app.
    static func temporaryPNG(_ doc: EditorDocument) -> URL? {
        guard let img = render(doc), let png = data(img, type: .png, scale: doc.scale) else { return nil }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Retouche", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(tr("Screenshot", "Capture") + " \(timestamp()).png")
        do { try png.write(to: url); return url } catch { return nil }
    }
}

// MARK: - Document actions for files and the pasteboard

extension EditorDocument {
    func copyResult() {
        guard let img = Exporter.render(self) else { NSSound.beep(); return }
        if Exporter.copyToPasteboard(img, scale: scale) {
            show(tr("Image copied: paste it anywhere (⌘V)", "Image copiée : colle-la où tu veux (⌘V)"))
        }
    }

    func paste(appendBelow: Bool? = nil) {
        guard let loaded = ImageLoader.read(from: .general) else {
            show(tr("No image on the clipboard", "Pas d'image dans le presse-papiers"))
            return
        }
        if let below = appendBelow, image != nil {
            append(loaded.0, otherScale: loaded.1, below: below)
        } else {
            load(loaded.0, scale: loaded.1)
        }
    }

    func openPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.begin { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            if let loaded = ImageLoader.load(url: url) {
                self.load(loaded.0, scale: loaded.1)
            } else {
                self.show(tr("Unreadable image", "Image illisible"))
            }
        }
    }

    func savePanel() {
        guard let img = Exporter.render(self) else { NSSound.beep(); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = tr("Screenshot", "Capture") + " \(Exporter.timestamp()).png"
        let k = scale
        panel.begin { [weak self] resp in
            guard resp == .OK, let url = panel.url else { return }
            let ext = url.pathExtension.lowercased()
            let type: UTType = (ext == "jpg" || ext == "jpeg") ? .jpeg : .png
            guard let data = Exporter.data(img, type: type, scale: k) else { return }
            do {
                try data.write(to: url)
                self?.show(tr("Saved: ", "Enregistrée : ") + url.lastPathComponent)
            } catch {
                self?.show(tr("Save failed: ", "Échec de l'enregistrement : ") + error.localizedDescription)
            }
        }
    }

    /// Runs the interactive macOS screenshot tool, then loads the result.
    func captureRegion() {
        // screencapture runs on our behalf, so macOS checks *our* Screen Recording permission.
        // Without it the capture silently returns an empty or desktop-only image.
        guard CGPreflightScreenCaptureAccess() else {
            askForScreenRecordingPermission()
            return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("retouche-capture-\(UUID().uuidString).png")
        NSApp.hide(nil)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            let ok = await Task.detached(priority: .userInitiated) { () -> Bool in
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = ["-i", "-o", url.path]
                do { try p.run() } catch { return false }
                p.waitUntilExit()
                return true
            }.value
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
            guard ok else { self.show(tr("Could not run screencapture", "Impossible de lancer screencapture")); return }
            if let loaded = ImageLoader.load(url: url) {
                self.load(loaded.0, scale: loaded.1)
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    /// Explains the Screen Recording permission and opens the right settings pane.
    /// macOS only applies a newly granted permission after the app is relaunched.
    private func askForScreenRecordingPermission() {
        // Registers Retouche in the settings list (shows the system prompt the first time only).
        _ = CGRequestScreenCaptureAccess()

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = tr("Allow Retouche to capture the screen",
                               "Autoriser Retouche à capturer l'écran")
        alert.informativeText = tr(
            "In System Settings › Privacy & Security › Screen & System Audio Recording, turn Retouche on, then quit and reopen Retouche. "
            + "Retouche only captures the area you select; it never records audio.\n\n"
            + "Without this permission you can still paste screenshots (⌃⇧⌘4, then ⌘V).",
            "Dans Réglages Système › Confidentialité et sécurité › Enregistrement de l'écran et de l'audio du système, active Retouche, puis quitte et rouvre Retouche. "
            + "Retouche ne capture que la zone que tu sélectionnes et n'enregistre jamais le son.\n\n"
            + "Sans cette autorisation, tu peux toujours coller une capture (⌃⇧⌘4, puis ⌘V).")
        alert.addButton(withTitle: tr("Open System Settings", "Ouvrir Réglages Système"))
        alert.addButton(withTitle: tr("Later", "Plus tard"))
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
