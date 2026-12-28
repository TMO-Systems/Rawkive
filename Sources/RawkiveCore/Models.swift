import Foundation

/// What a file is. Decides which folder it is sorted into.
public enum MediaCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case photo, raw, video, spherical, audio, sidecar
    public var id: String { rawValue }
    /// Everything except the sidecar files, in the order it is shown.
    public static let recordings: [MediaCategory] = [.raw, .photo, .video, .audio, .spherical]
}

/// What kind of device recorded a card.
public enum DeviceKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case camera, drone, spherical, actionCam, recorder, unknown
    public var id: String { rawValue }
}

/// Identifies one exact state of a file, so later changes can be noticed.
public struct FileStamp: Equatable, Sendable {
    public let device: Int32
    public let inode: UInt64
    public let size: Int64
    public let modifiedSeconds: Int
    public let modifiedNanoseconds: Int
    /// Also changes if a program edits the file and puts the old time back. Not part of ==, because labels change it, too.
    let changed: [Int]

    public static func == (a: FileStamp, b: FileStamp) -> Bool {
        (a.device, a.inode, a.size, a.modifiedSeconds, a.modifiedNanoseconds) == (b.device, b.inode, b.size, b.modifiedSeconds, b.modifiedNanoseconds)
    }

    public init?(_ url: URL) {
        var s = stat()
        guard lstat(url.path, &s) == 0, (s.st_mode & S_IFMT) == S_IFREG else { return nil }
        device = s.st_dev
        inode = s.st_ino
        size = s.st_size
        modifiedSeconds = s.st_mtimespec.tv_sec
        modifiedNanoseconds = s.st_mtimespec.tv_nsec
        changed = [s.st_ctimespec.tv_sec, s.st_ctimespec.tv_nsec]
    }
}

public struct MediaFile: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let relativePath: String
    public let category: MediaCategory
    public let size: Int64
    public let modified: Date
    /// Files with the same key belong together (RAW + JPG, video + flight data, both 360° lenses).
    public let groupKey: String
    /// Protected in the camera, so its original cannot be deleted.
    public var isProtected = false
    /// Belongs to no recording and is only copied with the whole card, such as the index files of a camera.
    public var isExtra = false

    public var name: String { url.lastPathComponent }
    public var stem: String { url.deletingPathExtension().lastPathComponent }
    public var ext: String { url.pathExtension.lowercased() }
    /// Small pictures that cameras make for their own screen.
    public var isThumbnail: Bool { category == .sidecar && (["thm", "scr"].contains(ext) || isInSonyFolder("THMBNL")) }
    /// Small versions of videos, for an app or for editing on slow computers.
    public var isProxy: Bool { category == .sidecar && (["lrf", "lrv"].contains(ext) || isInSonyFolder("SUB") || name.uppercased().hasPrefix("LRV_")) }
    private func isInSonyFolder(_ folder: String) -> Bool {
        let path = "/" + relativePath.uppercased()
        return ["/M4ROOT/", "/XDROOT/"].contains { path.contains($0 + folder + "/") }
    }

    /// Name, size and time: recognises a recording again in the copy history.
    public var ledgerKey: String {
        "\(name.lowercased())|\(size)|\(Int(modified.timeIntervalSince1970))"
    }
}

/// Where the date of a recording was found. Dates of the file system depend on the clock and the format of the card.
public enum DateSource: String, Sendable { case contents = "in the file", name = "file name", fileSystem = "file system" }

/// Recordings that belong together and are never separated.
public struct MediaGroup: Identifiable, Sendable {
    public var id: String { key }
    public let key: String
    public var files: [MediaFile]
    public var date: Date
    public var dateSource = DateSource.fileSystem
    public var camera: String?
    /// Pictures of one panorama or hyperlapse. They stay together in a folder of this name.
    public var set: String?

    public var primaries: [MediaFile] { files.filter { $0.category != .sidecar } }
    public var isSpherical: Bool { files.contains { $0.category == .spherical } }
    /// The file whose folder the sidecar files follow.
    public var lead: MediaFile? {
        files.first { $0.category == .spherical } ?? files.first { $0.category == .video }
            ?? files.first { $0.category == .raw } ?? primaries.first ?? files.first
    }
}

public struct CardContents: Sendable {
    public var root: URL
    public var groups: [MediaGroup]
    public var unknownFiles: [String]
    public var device: DeviceKind
    public var model: String?
    /// Folders and files that could not be read. A scan with errors is incomplete.
    public var unreadable: [String]
    /// Files that cameras and systems make for themselves, by extension. They are neither copied nor listed.
    public var ignored: [String: Int] = [:]
    /// Unknown files and those of the camera, except programs. Only copied where the card stays as it is.
    public var extras: [MediaFile] = []

    public var files: [MediaFile] { groups.flatMap(\.files) }
    public var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }
    public func count(_ category: MediaCategory) -> Int {
        files.reduce(0) { $0 + ($1.category == category ? 1 : 0) }
    }
}

/// Lets the interface pause and stop work that runs in the background.
public final class CancelToken: @unchecked Sendable {
    private let state = NSCondition()
    private var cancelled = false
    private var paused = false
    public init() {}

    public func cancel() { state.withLock { cancelled = true; state.broadcast() } }
    public func pause() { state.withLock { paused = true } }
    public func resume() { state.withLock { paused = false; state.broadcast() } }

    /// Waits as long as the work is paused, so call it only from the working thread.
    public var isCancelled: Bool {
        state.withLock {
            while paused, !cancelled { state.wait() }
            return cancelled
        }
    }
    public func check() throws { if isCancelled { throw CancellationError() } }
}
