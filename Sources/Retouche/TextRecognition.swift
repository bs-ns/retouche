import AppKit
import Vision

/// Text recognition (Vision, fully on-device) and sensitive information detection.
enum TextRecognition {

    static func recognize(_ image: CGImage) async throws -> [VNRecognizedTextObservation] {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false   // otherwise Vision "corrects" IPs and hostnames
            request.recognitionLanguages = Lang.isFrench ? ["fr-FR", "en-US"] : ["en-US", "fr-FR"]
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try handler.perform([request])
            return request.results ?? []
        }.value
    }

    /// Text from top to bottom, line by line.
    static func plainText(_ observations: [VNRecognizedTextObservation]) -> String {
        observations
            .sorted { a, b in
                // Vision's origin is at the bottom: a larger maxY means higher in the image.
                if abs(a.boundingBox.midY - b.boundingBox.midY) > min(a.boundingBox.height, b.boundingBox.height) / 2 {
                    return a.boundingBox.midY > b.boundingBox.midY
                }
                return a.boundingBox.minX < b.boundingBox.minX
            }
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    // Most specific first: text already matched is not matched again by a later pattern.
    static let patterns: [(SensitiveCategory, NSRegularExpression)] = {
        let defs: [(SensitiveCategory, String)] = [
            (.secret, #"(?:sha256~[A-Za-z0-9_\-]{10,}|eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}(?:\.[A-Za-z0-9_\-]+)?|gh[pousr]_[A-Za-z0-9]{20,}|xox[abposr]-[A-Za-z0-9\-]{10,}|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]+-----)"#),
            (.email, #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#),
            (.url, #"(?:https?|ssh|ftp)://[^\s"'<>]+"#),
            (.mac, #"\b(?:[0-9A-Fa-f]{2}[:\-]){5}[0-9A-Fa-f]{2}\b"#),
            (.ipv6, #"(?:\b(?:[0-9A-Fa-f]{1,4}:){3,7}[0-9A-Fa-f]{1,4}\b|(?:[0-9A-Fa-f]{1,4}:)*:(?::[0-9A-Fa-f]{1,4})+|\b(?:[0-9A-Fa-f]{1,4}:){1,7}:)"#),
            (.ipv4, #"\b(?:(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(?:/\d{1,2})?(?::\d{1,5})?\b"#),
            (.uuid, #"\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\b"#),
            (.hostname, #"\b(?:[A-Za-z0-9](?:[A-Za-z0-9\-]{0,61}[A-Za-z0-9])?\.){2,}[A-Za-z]{2,}\b|\b[A-Za-z0-9\-]+\.(?:com|net|org|io|fr|eu|de|uk|local|lan|internal|corp|intra|cloud)\b"#),
            (.longToken, #"\b[A-Za-z0-9+/_\-]{32,}={0,2}"#)
        ]
        return defs.compactMap { cat, pattern in
            (try? NSRegularExpression(pattern: pattern)).map { (cat, $0) }
        }
    }()

    static func findSensitive(in observations: [VNRecognizedTextObservation], imageSize: CGSize) -> [SensitiveFinding] {
        var findings: [SensitiveFinding] = []
        for obs in observations {
            guard let candidate = obs.topCandidates(1).first else { continue }
            let s = candidate.string
            let full = NSRange(s.startIndex..<s.endIndex, in: s)
            var taken: [NSRange] = []
            for (category, regex) in patterns {
                for match in regex.matches(in: s, range: full) {
                    if taken.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) { continue }
                    guard let range = Range(match.range, in: s) else { continue }
                    taken.append(match.range)
                    let box = (try? candidate.boundingBox(for: range))?.boundingBox ?? obs.boundingBox
                    let rect = CGRect(x: box.minX * imageSize.width,
                                      y: (1 - box.maxY) * imageSize.height,
                                      width: box.width * imageSize.width,
                                      height: box.height * imageSize.height)
                        .insetBy(dx: -4, dy: -3)
                    findings.append(SensitiveFinding(category: category, text: String(s[range]), rect: rect))
                }
            }
        }
        return findings
    }
}

extension EditorDocument {
    func copyRecognizedText() {
        guard let img = image, !busy else { return }
        busy = true
        Task { @MainActor in
            defer { self.busy = false }
            do {
                let obs = try await TextRecognition.recognize(img)
                let text = TextRecognition.plainText(obs)
                guard !text.isEmpty else { self.show(tr("No text recognized", "Aucun texte reconnu")); return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                let lines = text.split(separator: "\n").count
                self.show(tr("Text copied", "Texte copié") + " (\(lines) " + plural(lines, "line", "lines", "ligne", "lignes") + ")")
            } catch {
                self.show(tr("Text recognition failed: ", "Reconnaissance impossible : ") + error.localizedDescription)
            }
        }
    }

    func detectSensitive() {
        guard let img = image, !busy else { return }
        busy = true
        let size = imageSize
        Task { @MainActor in
            defer { self.busy = false }
            do {
                let obs = try await TextRecognition.recognize(img)
                let found = TextRecognition.findSensitive(in: obs, imageSize: size)
                if found.isEmpty {
                    self.show(tr("Nothing sensitive found", "Rien de sensible détecté"))
                } else {
                    self.findingsSheet = FindingsSheetModel(findings: found)
                }
            } catch {
                self.show(tr("Text recognition failed: ", "Reconnaissance impossible : ") + error.localizedDescription)
            }
        }
    }

    func applyFindings(_ findings: [SensitiveFinding], mode: RedactMode) {
        let chosen = findings.filter(\.include)
        findingsSheet = nil
        guard !chosen.isEmpty else { return }
        registerUndo()
        var style = self.style(for: .redact)
        style.redactMode = mode
        style.color = .black
        for f in chosen {
            annotations.append(Annotation(kind: .redact(f.rect), style: style))
        }
        show("\(chosen.count) " + plural(chosen.count, "area redacted", "areas redacted", "zone masquée", "zones masquées"))
    }
}
