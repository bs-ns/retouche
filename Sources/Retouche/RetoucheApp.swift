import AppKit
import SwiftUI

@main
struct RetoucheApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let doc = EditorDocument.shared  // singleton: no need for @StateObject

    var body: some Scene {
        Window("Retouche", id: "main") {
            ContentView(doc: doc)
        }
        .defaultSize(width: 1180, height: 800)
        .commands { AppCommands(doc: doc) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when the executable runs outside an .app bundle (swift run).
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        // If the clipboard already holds a screenshot, open it right away.
        let doc = EditorDocument.shared
        if !doc.hasImage, ImageLoader.pasteboardHasImage(), let loaded = ImageLoader.read(from: .general) {
            doc.load(loaded.0, scale: loaded.1)
            doc.show(tr("Clipboard screenshot loaded", "Capture du presse-papiers chargée"))
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Confirmation before quitting, so an image is not lost by accident (⌘Q, ⌘W, red button).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let doc = EditorDocument.shared
        guard doc.hasImage, doc.confirmQuit else { return .terminateNow }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = tr("Quit Retouche?", "Quitter Retouche ?")
        alert.informativeText = doc.annotations.isEmpty
            ? tr("The current image will be lost.", "L'image en cours sera perdue.")
            : tr("The image and its annotations will be lost. Copy or save it first if you still need it.",
                 "L'image et ses annotations seront perdues. Copie-la ou enregistre-la d'abord si tu en as encore besoin.")
        alert.addButton(withTitle: tr("Quit", "Quitter"))
        alert.addButton(withTitle: tr("Cancel", "Annuler"))
        alert.addButton(withTitle: tr("Copy and Quit", "Copier et quitter"))
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = tr("Don't ask again", "Ne plus demander")

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            if alert.suppressionButton?.state == .on { doc.confirmQuit = false }
            return .terminateNow
        case .alertThirdButtonReturn:
            if alert.suppressionButton?.state == .on { doc.confirmQuit = false }
            doc.copyResult()
            return .terminateNow
        default:
            return .terminateCancel
        }
    }

    /// Dropping an image on the Dock icon, or "Open With".
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first, let loaded = ImageLoader.load(url: url) else { return }
        EditorDocument.shared.load(loaded.0, scale: loaded.1)
    }

    static func showAbout() {
        let credits = NSAttributedString(
            string: tr("Created by Nicolas Bourgeois, with help from Claude (Anthropic).",
                       "Créé par Nicolas Bourgeois, avec l'aide de Claude (Anthropic)."),
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
        )
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "Retouche", .credits: credits])
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Copy / paste / undo: go to the text field being edited if there is one, otherwise to the image.
@MainActor
enum EditActions {
    static var textView: NSTextView? { NSApp.keyWindow?.firstResponder as? NSTextView }

    static func undo(_ doc: EditorDocument) {
        if let tv = textView {
            if let um = tv.undoManager, um.canUndo { um.undo() }
        } else {
            doc.undo()
        }
    }

    static func redo(_ doc: EditorDocument) {
        if let tv = textView {
            if let um = tv.undoManager, um.canRedo { um.redo() }
        } else {
            doc.redo()
        }
    }

    static func copy(_ doc: EditorDocument) {
        if let tv = textView { tv.copy(nil) } else { doc.copyResult() }
    }

    static func paste(_ doc: EditorDocument) {
        if let tv = textView { tv.paste(nil) } else { doc.paste() }
    }

    static func cut() { textView?.cut(nil) }
    static func selectAll() { textView?.selectAll(nil) }
}

struct AppCommands: Commands {
    @ObservedObject var doc: EditorDocument

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(tr("About Retouche", "À propos de Retouche")) { AppDelegate.showAbout() }
            Divider()
            Toggle(tr("Confirm Before Quitting", "Confirmer avant de quitter"), isOn: $doc.confirmQuit)
            Button(tr("Reset Tool Settings", "Réinitialiser les réglages des outils")) { doc.resetSettings() }
        }

        CommandGroup(replacing: .newItem) {
            Button(tr("Capture Screen Area", "Capturer une zone de l'écran")) { doc.captureRegion() }
                .keyboardShortcut("n")
            Button(tr("Open…", "Ouvrir…")) { doc.openPanel() }
                .keyboardShortcut("o")
        }

        CommandGroup(replacing: .saveItem) {
            Button(tr("Save As…", "Enregistrer sous…")) { doc.savePanel() }
                .keyboardShortcut("s")
                .disabled(!doc.hasImage)
        }

        CommandGroup(replacing: .undoRedo) {
            Button(tr("Undo", "Annuler")) { EditActions.undo(doc) }
                .keyboardShortcut("z")
            Button(tr("Redo", "Rétablir")) { EditActions.redo(doc) }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .pasteboard) {
            Button(tr("Cut", "Couper")) { EditActions.cut() }
                .keyboardShortcut("x")
            Button(tr("Copy", "Copier")) { EditActions.copy(doc) }
                .keyboardShortcut("c")
            Button(tr("Paste", "Coller")) { EditActions.paste(doc) }
                .keyboardShortcut("v")
            Button(tr("Paste on the Right", "Coller à droite")) { doc.paste(appendBelow: false) }
                .keyboardShortcut("v", modifiers: [.command, .option])
            Button(tr("Paste Below", "Coller en dessous")) { doc.paste(appendBelow: true) }
                .keyboardShortcut("v", modifiers: [.command, .option, .shift])
            Button(tr("Select All", "Tout sélectionner")) { EditActions.selectAll() }
                .keyboardShortcut("a")
            Divider()
            Button(tr("Duplicate Annotation", "Dupliquer l'annotation")) { doc.duplicateSelection() }
                .keyboardShortcut("d")
                .disabled(doc.selection == nil)
            Button(tr("Clear All Annotations", "Effacer toutes les annotations")) { doc.clearAnnotations() }
                .disabled(doc.annotations.isEmpty)
        }

        CommandMenu("Image") {
            Button(tr("Trim Empty Borders", "Rogner les bords vides")) { doc.autoTrim() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(!doc.hasImage)
            Button(tr("Copy Text from Image", "Copier le texte de l'image")) { doc.copyRecognizedText() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(!doc.hasImage)
            Button(tr("Redact Sensitive Info…", "Masquer les infos sensibles…")) { doc.detectSensitive() }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .disabled(!doc.hasImage)
            Divider()
            Toggle(tr("Frame Settings", "Réglages du cadre"), isOn: $doc.showFramePanel)
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Divider()
            Button(tr("Bring to Front", "Premier plan")) { doc.bringToFront() }
                .keyboardShortcut("]", modifiers: [.command, .shift])
                .disabled(doc.selection == nil)
            Button(tr("Send to Back", "Arrière-plan")) { doc.sendToBack() }
                .keyboardShortcut("[", modifiers: [.command, .shift])
                .disabled(doc.selection == nil)
        }

        CommandGroup(before: .toolbar) {
            Button(tr("Zoom In", "Zoom avant")) { doc.zoomIn() }
                .keyboardShortcut("+")
            Button(tr("Zoom Out", "Zoom arrière")) { doc.zoomOut() }
                .keyboardShortcut("-")
            Button(tr("Zoom to Fit", "Ajuster à la fenêtre")) { doc.zoomToFit() }
                .keyboardShortcut("0")
            Button(tr("Actual Size", "Taille réelle")) { doc.actualSize() }
                .keyboardShortcut("1")
            Divider()
        }
    }
}

/// Closing the only window quits the app: route the red button and ⌘W through
/// `applicationShouldTerminate`, so they get the same confirmation as ⌘Q.
/// Every other window delegate message is forwarded to SwiftUI's own delegate.
final class WindowCloseGuard: NSObject, NSWindowDelegate {
    private static var installed: [ObjectIdentifier: WindowCloseGuard] = [:]
    private weak var original: NSWindowDelegate?

    static func install(on window: NSWindow) {
        let key = ObjectIdentifier(window)
        guard installed[key] == nil else { return }
        let guardian = WindowCloseGuard()
        guardian.original = window.delegate
        installed[key] = guardian   // NSWindow.delegate is weak: keep it alive here
        window.delegate = guardian
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.terminate(nil)        // shows the alert; quitting closes the window
        return false
    }

    override func responds(to aSelector: Selector!) -> Bool {
        if aSelector == #selector(NSWindowDelegate.windowShouldClose(_:)) { return true }
        return super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let original, original.responds(to: aSelector) { return original }
        return super.forwardingTarget(for: aSelector)
    }
}
