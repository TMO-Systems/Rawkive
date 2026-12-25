import Foundation
import RawkiveCore

/// Both languages sit next to each other, so no translation can be forgotten.
let isGerman = (Bundle.main.object(forInfoDictionaryKey: "RawkiveLanguage") as? String
    ?? UserDefaults.standard.string(forKey: "language")
    ?? Locale.preferredLanguages.first ?? "en").hasPrefix("de")
func L(_ english: String, _ german: String) -> String { isGerman ? german : english }

func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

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
        case .unknown: L("Unknown", "Unbekannt")
        }
    }
}

extension DestinationMode {
    var title: String {
        switch self {
        case .single: L("One folder for everything", "Ein Ziel für alles")
        case .perCategory: L("By file type", "Pro Dateityp")
        case .rules: L("By type and device", "Pro Typ und Gerät")
        case .perCard: L("By card", "Pro Karte")
        }
    }
}

extension FolderLevel {
    var title: String {
        switch self {
        case .project: L("Project", "Projekt")
        case .year: L("Year (2026)", "Jahr (2026)")
        case .month: L("Month (2026-12)", "Monat (2026-12)")
        case .day: L("Day (2026-12-25)", "Tag (2026-12-25)")
        case .type: L("File type", "Dateityp")
        case .device: L("Camera model", "Kameramodell")
        }
    }
}

/// Reasons come from the core in English.
func localizedReason(_ reason: String) -> String {
    guard isGerman else { return reason }
    return [
        "changed while reading": "hat sich beim Lesen verändert", "checksum mismatch": "Prüfsumme stimmt nicht",
        "not on the card": "liegt nicht auf der Karte", "changed on the card": "wurde auf der Karte verändert",
        "copy changed or missing": "Kopie fehlt oder wurde verändert", "same file": "ist dieselbe Datei",
        "copy is on the same volume": "Kopie liegt auf demselben Laufwerk",
        "Permission denied": "Zugriff verweigert", "No space left on device": "kein Speicherplatz mehr",
        "Input/output error": "Lese- oder Schreibfehler", "No such file or directory": "Datei nicht gefunden",
        "Device not configured": "Laufwerk wurde getrennt", "Read-only file system": "Laufwerk ist schreibgeschützt",
    ][reason] ?? reason
}
