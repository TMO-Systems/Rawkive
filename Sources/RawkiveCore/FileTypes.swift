import Foundation

public enum FileTypes {
    public static let builtIn: [MediaCategory: Set<String>] = [
        .photo: ["jpg", "jpeg", "heic", "heif", "hif", "png", "tif", "tiff", "avif"],
        .raw: ["dng", "arw", "srf", "sr2", "cr2", "cr3", "crw", "nef", "nrw", "raf", "rw2", "rwl", "raw",
               "orf", "ori", "pef", "srw", "x3f", "3fr", "fff", "iiq", "gpr", "erf", "mrw"],
        .video: ["mp4", "mov", "m4v", "avi", "mts", "m2ts", "mxf", "mpg", "mpeg", "mkv", "3gp",
                 "braw", "r3d", "crm", "nev", "ari", "wmv"],
        .spherical: ["insv", "insp", "osv", "360"],
        .audio: ["wav", "mp3", "m4a", "aac", "aif", "aiff", "flac"],
        .sidecar: ["lrf", "lrv", "thm", "srt", "xmp", "xml", "aae", "gpx", "ass"],
    ]

    static let lookup: [String: MediaCategory] = {
        var table: [String: MediaCategory] = [:]
        for (category, extensions) in builtIn { for e in extensions { table[e] = category } }
        return table
    }()

    /// Files cameras and systems create for themselves. They are neither copied nor reported.
    static let housekeeping: Set<String> = [
        "ctg", "bin", "dat", "db", "ind", "bdm", "mpl", "cpi", "bnp", "int", "inp", "tdt", "tid",
        "log", "txt", "json", "ini", "dsc", "sav", "lic",
    ]

    /// - Parameter custom: extensions added by the user, lowercase and without a dot.
    public static func category(name: String, parents: [String], custom: [String: MediaCategory] = [:]) -> MediaCategory? {
        let ext = fileExtension(name)
        if let own = custom[ext], !programs.contains(ext) { return own }
        let folders = parents.map { $0.uppercased() }
        // DJI keeps thumbnails for its own screen in "MISC/THM".
        if ext == "scr", folders.contains("MISC"), folders.contains("THM") { return .sidecar }
        guard let category = lookup[ext] else { return nil }
        // Sony stores thumbnails and small preview clips in folders of their own.
        if folders.contains("M4ROOT") || folders.contains("XDROOT"), folders.contains("THMBNL") || folders.contains("SUB") { return .sidecar }
        // Insta360 also names its preview videos .insv or .mp4.
        if name.uppercased().hasPrefix("LRV_"), category == .spherical || category == .video { return .sidecar }
        return category
    }

    /// Files that macOS may run. A card must not be able to bring them along.
    static let programs: Set<String> = ["app", "command", "tool", "sh", "zsh", "bash", "plist", "dylib", "bundle", "pkg", "mpkg", "dmg", "scpt", "applescript",
                                        "workflow", "terminal", "mobileconfig", "webloc", "inetloc", "jar", "py", "rb", "pl", "kext", "prefpane", "saver", "service",
                                        "fileloc", "url", "csh", "tcsh", "ksh", "fish", "jnlp", "html", "htm", "xpc", "framework", "action", "scptd", "osax", "qlgenerator", "wdgt"]

    static func isHousekeeping(_ name: String) -> Bool {
        housekeeping.contains(fileExtension(name))
    }

    /// The slash keeps `URL` from asking for the current folder each time.
    private static func fileExtension(_ name: String) -> String { URL(fileURLWithPath: "/" + name).pathExtension.lowercased() }

    // Reading a pattern takes longer than using it, and a card can have thousands of files.
    nonisolated(unsafe) private static let sonyPart = /[MTS][0-9]{2}$/
    nonisolated(unsafe) private static let insta360 = /(?:VID|LRV|PRO_VID|PRO_LRV)_([0-9]{8}_[0-9]{6})_[0-9]{2}_([0-9]+)/
    nonisolated(unsafe) private static let goPro = /G[XHLS]([0-9]{6})/

    /// Builds the key shared by all files of one recording.
    static func groupKey(relativePath: String) -> String {
        let url = URL(fileURLWithPath: "/" + relativePath)
        var folder = url.deletingLastPathComponent().path.uppercased()
        var stem = url.deletingPathExtension().lastPathComponent.uppercased()
        let ext = url.pathExtension.uppercased()

        // Sony: CLIP/C0001.MP4, CLIP/C0001M01.XML, THMBNL/C0001T01.JPG, SUB/C0001S03.MP4
        for own in ["/M4ROOT", "/XDROOT"] {
            guard let range = folder.range(of: own + "/") else { continue }
            let sub = folder[range.upperBound...]
            if sub.hasPrefix("THMBNL") || sub.hasPrefix("SUB") || ext == "XML" {
                stem = stem.replacing(sonyPart, with: "")
            }
            folder = String(folder[..<range.lowerBound]) + own
        }
        // Insta360: VID_20240101_120000_00_001.insv (lens 1), _10_ (lens 2), LRV_…_01_ or _11_ (preview)
        if let m = stem.wholeMatch(of: insta360) {
            stem = "INSTA360_\(m.1)_\(m.2)"
        }
        // GoPro: GX010123.MP4 has the preview GL010123.LRV
        if let m = stem.wholeMatch(of: goPro) { stem = "GOPRO_\(m.1)" }
        return folder + "/" + stem
    }
}
