# Retouche

*[English version](README.md)*

Petite application macOS pour annoter une capture d'écran : on colle, on annote, on recopie.

Créée par Nicolas Bourgeois, avec l'aide de Claude.

![screenshot](docs/screenshot1.png)

Les outils, leurs réglages et les actions sur l'image sont dans une barre latérale, à gauche ; l'image occupe le reste de la fenêtre. Sur macOS 26 et plus récent, c'est du Liquid Glass ; avant, des matériaux translucides.

## Compiler

Il faut macOS 14 ou plus récent et les outils Xcode (`xcode-select --install` suffit si Xcode n'est pas installé).

```bash
./build.sh            # crée Retouche.app dans ce dossier
./build.sh --install  # et la copie dans /Applications
```

Pour publier un `.dmg` signé et notarisé : voir [RELEASING.md](RELEASING.md).

Pour développer : `swift run`, ou `open Package.swift` pour travailler dans Xcode.

Au premier lancement de « Capturer une zone » (⌘N), macOS demande l'autorisation **Enregistrement de l'écran et de l'audio du système** (Réglages Système › Confidentialité et sécurité) ; après l'avoir accordée, quitte et rouvre Retouche. Retouche n'enregistre jamais le son : la formulation est celle de macOS. Pour garder cette autorisation d'un build à l'autre, lance une fois `./make-dev-cert.sh` : les builds sont alors signés avec un certificat local stable au lieu d'une signature ad hoc.

## Flux de travail

1. Fais une capture vers le presse-papiers (⌃⇧⌘4), ou ⌘N dans Retouche.
2. Lance Retouche : la capture du presse-papiers s'ouvre toute seule. Sinon ⌘V, ou glisse un fichier.
3. Annote.
4. ⌘C pour copier le résultat, ⌘S pour l'enregistrer, ou glisse la pastille « Glisser l'image » (en bas à gauche)
   vers Slack, Mail, Teams ou le Finder.

## Outils (raccourci à une touche quand l'image a le focus)

| Touche | Outil | Remarques |
|---|---|---|
| V | Sélection | Déplacer, redimensionner par les poignées. ⌘-clic sélectionne aussi avec les autres outils. |
| C | Rogner | Formats libre, 16:9, 4:3, 3:2, 1:1. ↩ ou double-clic pour valider. Bouton « Rogner les bords vides » (⇧⌘K). |
| A | Flèche | Maj = angles de 45°. La poignée du milieu courbe la flèche (ou option « Courbe »). |
| R | Rectangle | Maj = carré. |
| E | Ellipse | Maj = cercle. |
| H | Surligneur | **Toujours horizontal** : seule la position verticale du clic compte. Mode « produit » : le texte reste lisible. |
| P | Crayon | Trait libre lissé. |
| T | Texte | ↩ valide, ⌥↩ nouvelle ligne, Échap annule. Double-clic sur un texte pour le modifier. Fond optionnel : automatique ou couleur au choix, opacité réglable (0 % = transparent). |
| N | Pastille numérotée | 1, 2, 3… automatiquement. Renumérotation après suppression. |
| B | Masquer | Pixeliser, Flouter ou Opaque. Pour des données sensibles, préfère **Opaque** : un flou léger peut parfois être inversé. |
| S | Projecteur | Assombrit tout sauf la zone. Plusieurs projecteurs possibles. |
| M | Loupe | Clique sur le détail (la bulle se place à côté) ou glisse jusqu'à l'endroit voulu. Poignées : source et rayon. La loupe ne révèle jamais une zone masquée. |

Couleur (palette + sélecteur avec opacité) et épaisseur se règlent dans la barre latérale, sous les outils.
Si une annotation est sélectionnée, les réglages s'appliquent à elle ; sinon, ils deviennent ceux de l'outil.

## Autres fonctions

- **Infos sensibles** (⇧⌘M) : reconnaissance de texte locale (Vision) puis repérage des adresses IPv4/IPv6/MAC,
  e-mails, URL, FQDN, UUID, jetons (`sha256~…` OpenShift, JWT, GitHub, Slack, AWS…). On choisit ce qu'on masque.
- **Copier le texte** (⇧⌘T) : OCR de l'image vers le presse-papiers (pratique pour un message d'erreur).
- **Cadre** (⇧⌘F) : marge, fond (ou transparent : conservé en PNG et à la copie, blanc en JPEG), coins arrondis, ombre portée, bordure. Inclus à l'export.
- **Captures de fenêtre** (⇧⌘4 puis Espace) : la marge transparente de l'ombre est retirée automatiquement ; ⌘Z la remet.
- **Assembler** : ⌥⌘V colle une seconde capture à droite, ⌥⇧⌘V en dessous (ou ⌥-glisser un fichier).
- Annuler / rétablir illimités (⌘Z / ⇧⌘Z), dupliquer (⌘D), premier plan / arrière-plan (⇧⌘] / ⇧⌘[),
  déplacement au clavier (flèches, Maj = ×10), suppression (⌫).
- Quitter (⌘Q, ⌘W ou le bouton rouge) demande confirmation tant qu'une image est ouverte, avec une option « Copier et quitter ». Désactivable dans l'alerte ou dans le menu Retouche.
- Zoom : ⌘+ / ⌘−, ⌘0 ajuster, ⌘1 taille réelle, pincement du trackpad, ⌘ + molette.
- Les captures Retina gardent leur résolution ; l'épaisseur des traits est en points, donc identique quelle que soit l'échelle.

## Organisation du code

| Fichier | Rôle |
|---|---|
| `Model.swift` | Annotations, outils, styles, poignées |
| `EditorDocument.swift` | État, annuler/rétablir, rognage, assemblage |
| `Renderer.swift` | Dessin Core Graphics (écran et export), tests de clic |
| `Effects.swift` | Flou / pixellisation Core Image, détection des bords vides |
| `CanvasView.swift` | Vue AppKit : souris, clavier, édition du texte, glisser-déposer |
| `ContentView.swift` | Interface SwiftUI : outils, styles, cadre, feuille des infos sensibles |
| `TextRecognition.swift` | OCR Vision et motifs d'informations sensibles |
| `ImportExport.swift` | Presse-papiers, fichiers, capture d'écran, export PNG/JPEG |
| `RetoucheApp.swift` | Application, menus, raccourcis |
| `Glass.swift` | Effets Liquid Glass, avec un matériau translucide avant macOS 26 |
| `Localization.swift` | Interface en français si le Mac est en français, en anglais sinon |

Les annotations restent des objets vectoriels modifiables ; l'image n'est « aplatie » qu'à l'export.
