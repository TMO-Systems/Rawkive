import Foundation
import RawkiveCore

/// Both languages sit next to each other, so no translation can be forgotten.
let isGerman = (Bundle.main.object(forInfoDictionaryKey: "RawkiveLanguage") as? String
    ?? UserDefaults.standard.string(forKey: "language")
    ?? Locale.preferredLanguages.first ?? "en").hasPrefix("de")
func L(_ english: String, _ german: String) -> String { isGerman ? german : english }

private let byteFormat: ByteCountFormatter = {
    let f = ByteCountFormatter()
    f.countStyle = .file; f.allowsNonnumericFormatting = false
    return f
}()
@MainActor func bytes(_ n: Int64) -> String { n == 0 ? "0 KB" : byteFormat.string(fromByteCount: n) }

func files(_ n: Int) -> String { n == 1 ? L("1 file", "1 Datei") : L("\(n) files", "\(n) Dateien") }
func folders(_ n: Int) -> String { n == 1 ? L("1 folder", "1 Ordner") : L("\(n) folders", "\(n) Ordner") }
/// Never says 100 % before everything is done.
func percent(_ fraction: Double) -> Int { fraction >= 1 ? 100 : min(99, Int((fraction * 100).rounded())) }

extension MediaCategory {
    var title: String {
        switch self {
        case .photo: L("Photos", "Fotos")
        case .raw: L("RAW photos", "RAW-Fotos")
        case .video: L("Videos", "Videos")
        case .spherical: L("360° footage", "360°-Aufnahmen")
        case .audio: L("Audio", "Audio")
        case .sidecar: L("Companion files", "Begleitdateien")
        }
    }
    var icon: String {
        switch self {
        case .photo: "photo"
        case .raw: "camera.aperture"
        case .video: "video"
        case .spherical: "view.3d"
        case .audio: "waveform"
        case .sidecar: "doc.text"
        }
    }
}

extension DeviceKind {
    var title: String {
        switch self {
        case .camera: L("Camera", "Kamera")
        case .drone: L("Drone", "Drohne")
        case .spherical: L("360° camera", "360°-Kamera")
        case .actionCam: L("Action cam", "Actioncam")
        case .recorder: L("Audio recorder", "Tonrekorder")
        case .unknown: L("Unknown", "Unbekannt")
        }
    }
}

/// Reasons come from the core in English.
func localizedReason(_ reason: String) -> String {
    guard isGerman else { return reason }
    // "second copy" is in the history of versions before 0.21.
    for (prefix, text) in [(FileFailure.backup, "Backup: "), ("second copy: ", "zweite Kopie: "), (FileFailure.reading, "nicht lesbar, ")] where reason.hasPrefix(prefix) {
        return text + localizedReason(String(reason.dropFirst(prefix.count)))
    }
    return [
        "changed while reading": "hat sich beim Lesen verändert", "checksum mismatch": "Prüfsumme stimmt nicht",
        "protected in the camera": "in der Kamera geschützt", "not on the card": "liegt nicht auf der Karte", "changed on the card": "wurde auf der Karte verändert",
        "copy changed or missing": "Kopie fehlt oder wurde verändert", "same file": "ist dieselbe Datei",
        "copy is on the same volume": "Kopie liegt auf demselben Laufwerk",
        "Permission denied": "Zugriff verweigert", "No space left on device": "kein Speicherplatz mehr",
        "Input/output error": "Lese- oder Schreibfehler", "No such file or directory": "Datei nicht gefunden",
        "Device not configured": "Laufwerk wurde getrennt", "Read-only file system": "Laufwerk ist schreibgeschützt",
    ][reason] ?? reason
}
