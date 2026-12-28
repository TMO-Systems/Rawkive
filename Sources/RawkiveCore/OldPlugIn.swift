import Foundation

/// Versions 0.20 to 0.21.3 could add a small plug-in to Lightroom Classic. It no longer has a use.
public enum OldPlugIn {
    /// Removes the plug-in and its open jobs, nothing else. Photos and catalogs are elsewhere and stay as they are.
    /// - Parameter support: the folder “Application Support”.
    /// - Returns: true if there was a plug-in.
    @discardableResult public static func remove(from support: URL) -> Bool {
        let fm = FileManager.default
        let jobs = support.appendingPathComponent("Rawkive/Lightroom")
        for job in (try? fm.contentsOfDirectory(at: jobs, includingPropertiesForKeys: nil)) ?? [] where job.pathExtension == "job" { try? fm.removeItem(at: job) }
        // Fails if anything else is in it, and that is intended.
        rmdir(jobs.path)

        let plugIn = support.appendingPathComponent("Adobe/Lightroom/Modules/Rawkive.lrplugin")
        // Only the one that Rawkive put there itself.
        guard let info = try? String(contentsOf: plugIn.appendingPathComponent("Info.lua"), encoding: .utf8), info.contains("io.github.tmo-systems.rawkive.lightroom") else { return false }
        return (try? fm.removeItem(at: plugIn)) != nil
    }
}
