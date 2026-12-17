# Retouche

*[Version française](README.fr.md)*

A small macOS app to annotate screenshots: paste, annotate, copy back.

Created by Nicolas Bourgeois, with help from Claude.

![screenshot](docs/screenshot1.png)

Tools, tool settings and image actions sit in a glass sidebar on the left; the image fills the rest of the window. On macOS 26 and later this uses Liquid Glass, earlier versions get translucent materials.

The interface is in French when the Mac's preferred language is French, and in English otherwise.

## Build

Requires macOS 14 or later and the Xcode command line tools (`xcode-select --install` is enough; full Xcode is not needed).

```bash
./build.sh            # creates Retouche.app in this folder
./build.sh --install  # and copies it to /Applications
```

To publish a signed, notarized `.dmg`: see [RELEASING.md](RELEASING.md).

For development: `swift run`, or `open Package.swift` to work in Xcode.

The first time you use "Capture Screen Area" (⌘N), macOS asks for the **Screen & System Audio Recording**
permission (System Settings › Privacy & Security); quit and reopen Retouche after allowing it. Retouche never
records audio: the wording is macOS's. To keep that permission across local rebuilds, run `./make-dev-cert.sh`
once: builds are then signed with a stable local certificate instead of an ad hoc signature.

## Workflow

1. Take a screenshot to the clipboard (⌃⇧⌘4), or press ⌘N in Retouche.
2. Launch Retouche: the clipboard screenshot opens automatically. Otherwise ⌘V, or drop a file.
3. Annotate.
4. ⌘C to copy the result, ⌘S to save it, or drag the "Drag image" chip (bottom left)
   to Slack, Mail, Teams or the Finder.

## Tools (single-key shortcut when the image has focus)

| Key | Tool | Notes |
|---|---|---|
| V | Select | Move, resize with the handles. ⌘-click also selects with any other tool. |
| C | Crop | Free, 16:9, 4:3, 3:2, 1:1. ↩ or double-click to apply. "Trim empty borders" button (⇧⌘K). |
| A | Arrow | Shift = 45° angles. The middle handle bends the arrow (or use the "Curved" option). |
| R | Rectangle | Shift = square. |
| E | Ellipse | Shift = circle. |
| H | Highlighter | **Always horizontal**: only the vertical position of the click matters. Multiply blend keeps text readable. |
| P | Pen | Smoothed freehand stroke. |
| T | Text | ↩ to confirm, ⌥↩ for a new line, Esc to cancel. Double-click a text to edit it. Optional background: automatic or custom colour, adjustable opacity (0 % = transparent). |
| N | Numbered badge | 1, 2, 3… automatically. Renumbered after a deletion. |
| B | Redact | Pixelate, Blur or Solid. For sensitive data, prefer **Solid**: a light blur can sometimes be reversed. |
| S | Spotlight | Dims everything except the area. Several spotlights are allowed. |
| M | Magnifier | Click the detail (the bubble is placed next to it) or drag to where you want it. Handles: source and radius. The magnifier never reveals a redacted area. |

Colour (palette + picker with opacity) and thickness are set in the sidebar, under the tools.
With an annotation selected, the settings apply to it; otherwise they become the tool's defaults.

## Other features

- **Sensitive info** (⇧⌘M): on-device text recognition (Vision), then detection of IPv4/IPv6/MAC addresses,
  emails, URLs, FQDNs, UUIDs and tokens (OpenShift `sha256~…`, JWT, GitHub, Slack, AWS…). You choose what to redact.
- **Copy text** (⇧⌘T): OCR of the image to the clipboard (handy for an error message).
- **Frame** (⇧⌘F): padding, background (or transparent: kept in PNG and when copying, white in JPEG), rounded corners, drop shadow, border. Included in the export.
- **Window screenshots** (⇧⌘4, then Space) lose their transparent drop-shadow margin automatically; ⌘Z brings it back.
- **Stitch**: ⌥⌘V pastes a second screenshot on the right, ⌥⇧⌘V below (or ⌥-drop a file).
- Unlimited undo / redo (⌘Z / ⇧⌘Z), duplicate (⌘D), bring to front / send to back (⇧⌘] / ⇧⌘[),
  keyboard nudging (arrow keys, Shift = ×10), delete (⌫).
- Quitting (⌘Q, ⌘W or the red button) asks for confirmation while an image is open, with a "Copy and Quit" option. It can be turned off in the alert or in the Retouche menu.
- Zoom: ⌘+ / ⌘−, ⌘0 fit, ⌘1 actual size, trackpad pinch, ⌘ + scroll wheel.
- Retina screenshots keep their resolution; stroke widths are in points, so they look the same at any scale.

## Code layout

| File | Role |
|---|---|
| `Model.swift` | Annotations, tools, styles, handles |
| `EditorDocument.swift` | State, undo/redo, crop, stitching |
| `Renderer.swift` | Core Graphics drawing (screen and export), hit testing |
| `Effects.swift` | Core Image blur / pixelation, empty border detection |
| `CanvasView.swift` | AppKit view: mouse, keyboard, text editing, drag and drop |
| `ContentView.swift` | SwiftUI interface: tools, styles, frame, sensitive info sheet |
| `TextRecognition.swift` | Vision OCR and sensitive information patterns |
| `ImportExport.swift` | Clipboard, files, screen capture, PNG/JPEG export |
| `RetoucheApp.swift` | App, menus, shortcuts |
| `Localization.swift` | French UI on a French Mac, English otherwise |
| `Glass.swift` | Liquid Glass modifiers, with a material fallback before macOS 26 |

Annotations stay editable vector objects; the image is only flattened on export.

The project deliberately uses no SwiftUI macros (`@State`, `@Observable`…), so it builds with the
Command Line Tools alone, and localization uses a small `tr("English", "Français")` helper rather than
String Catalogs, which need Xcode to compile.
