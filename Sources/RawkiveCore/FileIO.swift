import CryptoKit
import Foundation

public enum FileIOError: Error { case posix(Int32, String), changedWhileReading, mismatch, wrongSource }

/// How fast reading was, in bytes and seconds.
typealias ReadTimer = (Int64, Double) -> Void

enum FileIO {
    static let chunk = 4 << 20

    static func fail(_ path: String) -> FileIOError { .posix(errno, path) }

    /// Reads past the cache, so the drive itself is checked and not the memory.
    static func hash(_ url: URL, cancel: CancelToken, timer: ReadTimer? = nil, progress: (Int64) -> Void = { _ in }) throws -> Data {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw fail(url.path) }
        defer { close(fd) }
        dropCache(fd)
        _ = fcntl(fd, F_NOCACHE, 1)
        return try stream(fd, path: url.path, cancel: cancel, timer: timer, progress: progress)
    }

    /// F_NOCACHE still uses pages that another program left in memory. Writes them to the drive and forgets them.
    private static func dropCache(_ fd: Int32) {
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_size > 0 else { return }
        _ = fsync(fd)
        guard let m = mmap(nil, Int(s.st_size), PROT_READ, MAP_SHARED, fd, 0), m != MAP_FAILED else { return }
        msync(m, Int(s.st_size), MS_INVALIDATE)
        munmap(m, Int(s.st_size))
    }

    /// Runs the same work for every drive at once.
    static func each(_ count: Int, _ body: (Int) -> Void) {
        if count == 1 { body(0) } else { DispatchQueue.concurrentPerform(iterations: count, execute: body) }
    }

    /// Reads once and writes to all of `partials`. Returns the hash of what was read. Never replaces a file.
    /// A drive that fails does not stop the others. Its error is returned in the same order.
    static func copy(_ source: URL, to partials: [URL], cancel: CancelToken, timer: ReadTimer? = nil, progress: (Int64) -> Void) throws -> (hash: Data, errors: [Error?]) {
        let input = open(source.path, O_RDONLY | O_NOFOLLOW)
        guard input >= 0 else { throw fail(source.path) }
        defer { close(input) }
        _ = fcntl(input, F_NOCACHE, 1)
        var errors = [Error?](repeating: nil, count: partials.count)
        var outputs: [Int32] = []
        defer { for fd in outputs where fd >= 0 { close(fd) } }
        for (i, partial) in partials.enumerated() {
            let fd = open(partial.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
            if fd < 0 { errors[i] = fail(partial.path) }
            // Otherwise the copy stays in memory, and reading it back would not check the drive.
            else { _ = fcntl(fd, F_NOCACHE, 1) }
            outputs.append(fd)
        }
        let lock = NSLock()
        func onEach(_ work: (Int32, String) throws -> Void) throws {
            let open = errors.indices.filter { errors[$0] == nil }
            if !open.isEmpty {
                each(open.count) { n in
                    let i = open[n]
                    do { try work(outputs[i], partials[i].path) } catch { lock.withLock { errors[i] = error } }
                }
            }
            if !errors.contains(where: { $0 == nil }), let first = errors.first ?? nil { throw first }
        }
        let digest = try stream(input, path: source.path, cancel: cancel, timer: timer, progress: progress) { buffer in
            try onEach { output, path in
                var offset = 0
                while offset < buffer.count {
                    let n = write(output, buffer.baseAddress! + offset, buffer.count - offset)
                    if n < 0 { if errno == EINTR { continue }; throw fail(path) }
                    offset += n
                }
            }
        }
        // Hands the data to the drive before the file gets its name. `settle` empties the drive's own buffer.
        try onEach { output, path in
            if fcntl(output, F_BARRIERFSYNC) != 0, fcntl(output, F_FULLFSYNC) != 0, fsync(output) != 0 { throw fail(path) }
        }
        return (digest, errors)
    }

    /// Makes sure that files and their names survive a power failure. Call it before anything is reported or deleted.
    static func settle(_ folders: Set<String>) throws {
        var done = Set<String>()
        for folder in folders {
            var url = URL(fileURLWithPath: folder), device: Int32?
            // New folders above need their names saved, too.
            while url.path != "/", !done.contains(url.path) {
                var s = stat()
                guard lstat(url.path, &s) == 0, s.st_dev == device ?? s.st_dev else { break }
                device = s.st_dev
                done.insert(url.path)
                let fd = open(url.path, O_RDONLY)
                if fd < 0 {
                    // Folders above can be closed to this app.
                    if url.path == folder { throw fail(url.path) }
                    break
                }
                let ok = fcntl(fd, F_FULLFSYNC) == 0 || fsync(fd) == 0, code = errno
                close(fd)
                // Network drives cannot do this for folders.
                if !ok, ![EINVAL, ENOTSUP, ENOTTY, ENOSYS, EBADF, EPERM, EACCES].contains(code) { throw FileIOError.posix(code, url.path) }
                url.deleteLastPathComponent()
            }
        }
    }

    /// A few pieces of the contents. Tells apart files that share name, size and time without reading them whole.
    static func sample(_ url: URL, size: Int64) -> Data? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        let length: Int64 = 16384
        var result = Data()
        for start in size <= 3 * length ? [0, length, 2 * length] : [0, size / 2, size - length] {
            var part = Data(count: Int(length))
            let n = part.withUnsafeMutableBytes { pread(fd, $0.baseAddress!, Int(length), start) }
            guard n >= 0 else { return nil }
            result += part.prefix(n)
        }
        return result
    }

    /// Removes what a crash or power failure left behind. Fresh ones may belong to another Mac.
    static func removeLeftovers(in folder: URL, olderThan age: TimeInterval = 86400) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            guard let m = name.wholeMatch(of: /\.rawkive-([0-9A-F-]{36})\.partial/), UUID(uuidString: String(m.1)) != nil else { continue }
            let url = folder.appendingPathComponent(name)
            if let s = FileStamp(url), Date().timeIntervalSince1970 - Double(s.modifiedSeconds) > age { unlink(url.path) }
        }
    }

    /// Reads the next part while the last one is hashed and handed to `body`, so the slowest drive never waits.
    private static func stream(_ fd: Int32, path: String, cancel: CancelToken, timer: ReadTimer?, progress: (Int64) -> Void, _ body: (UnsafeRawBufferPointer) throws -> Void = { _ in }) throws -> Data {
        let buffers = [0, 1].map { _ in UnsafeMutableRawBufferPointer.allocate(byteCount: chunk, alignment: 16384) }
        defer { for b in buffers { b.deallocate() } }
        func fill(_ i: Int) -> Result<Int, Error> {
            while true {
                let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW), n = read(fd, buffers[i].baseAddress!, chunk)
                if n > 0 { timer?(Int64(n), Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e9) }
                if n >= 0 { return .success(n) }
                if errno != EINTR { return .failure(fail(path)) }
            }
        }
        var hasher = SHA256(), i = 0
        try cancel.check()
        var count = try fill(i).get()
        while count > 0 {
            try cancel.check()
            let part = UnsafeRawBufferPointer(rebasing: buffers[i][0..<count])
            var next = Result<Int, Error>.success(0), failure: Error?
            func work(_ step: Int) {
                switch step {
                case 0: next = fill(1 - i)
                case 1: hasher.update(bufferPointer: part)
                default: do { try body(part) } catch { failure = error }
                }
            }
            // A short part is nearly always the last one. Then there is nothing to do at the same time.
            if count < chunk { (0..<3).forEach(work) } else { each(3, work) }
            if let failure { throw failure }
            progress(Int64(count))
            count = try next.get()
            i = 1 - i
        }
        return Data(hasher.finalize())
    }

    /// Gives the finished file its name, but only if that name is still free.
    static func publish(_ partial: URL, as final: URL) throws {
        if renamex_np(partial.path, final.path, UInt32(RENAME_EXCL)) == 0 { return }
        guard errno == ENOTSUP || errno == EINVAL else { throw fail(final.path) }
        // Some file systems lack the exclusive rename. Check first there.
        var s = stat()
        guard lstat(final.path, &s) != 0, errno == ENOENT else { throw FileIOError.posix(EEXIST, final.path) }
        guard rename(partial.path, final.path) == 0 else { throw fail(final.path) }
    }

    /// True for cloud files whose contents are not on this Mac.
    static func isDataless(_ url: URL) -> Bool {
        #if DEBUG
        if PretendedClouds.shared.contains(url) { return true }
        #endif
        var s = stat()
        return lstat(url.path, &s) == 0 && (s.st_flags & 0x4000_0000) != 0
    }

    /// A network drive or a folder that a cloud service looks after. Reading there can be slow or cause a download.
    static func isRemote(_ url: URL) -> Bool {
        if isCloud(url) { return true }
        var u = url
        while !FileManager.default.fileExists(atPath: u.path), u.path != "/" { u.deleteLastPathComponent() }
        return (try? u.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == false
    }
    static func isCloud(_ url: URL) -> Bool {
        let path = url.canonical.path
        return path.contains("/Library/CloudStorage/") || path.contains("/Library/Mobile Documents/") || (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) == true
    }
}

#if DEBUG
/// Only macOS can make a real cloud file. Tests name the files that count as one.
final class PretendedClouds: @unchecked Sendable {
    static let shared = PretendedClouds()
    private let lock = NSLock()
    private var paths = Set<String>()
    func add(_ url: URL) { lock.withLock { _ = paths.insert(url.canonical.path) } }
    func remove(_ url: URL) { lock.withLock { _ = paths.remove(url.canonical.path) } }
    func contains(_ url: URL) -> Bool { lock.withLock { !paths.isEmpty && paths.contains(url.canonical.path) } }
}
#endif

extension URL {
    /// The true path without symbolic links. Parts that do not exist yet are kept as they are.
    /// `resolvingSymlinksInPath` is not enough, because it hides "/private".
    var canonical: URL {
        var existing = standardizedFileURL
        var rest: [String] = []
        while true {
            if let path = realpath(existing.path, nil) {
                defer { free(path) }
                return rest.reversed().reduce(URL(fileURLWithPath: String(cString: path))) { $0.appendingPathComponent($1) }
            }
            if existing.path == "/" { return self }
            rest.append(existing.lastPathComponent)
            existing.deleteLastPathComponent()
        }
    }
}
