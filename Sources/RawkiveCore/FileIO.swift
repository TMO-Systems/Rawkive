import CryptoKit
import Foundation

public enum FileIOError: Error { case posix(Int32, String), changedWhileReading, mismatch }

enum FileIO {
    static let chunk = 4 << 20

    static func fail(_ path: String) -> FileIOError { .posix(errno, path) }

    /// Reads past the cache, so the drive itself is checked and not the memory.
    static func hash(_ url: URL, cancel: CancelToken, progress: (Int64) -> Void = { _ in }) throws -> Data {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw fail(url.path) }
        defer { close(fd) }
        _ = fcntl(fd, F_NOCACHE, 1)
        return try stream(fd, path: url.path, cancel: cancel) { progress(Int64($0.count)) }
    }

    /// Writes to `partial` and returns the hash of what was read. Never replaces a file.
    static func copy(_ source: URL, to partial: URL, cancel: CancelToken, progress: (Int64) -> Void) throws -> Data {
        let input = open(source.path, O_RDONLY | O_NOFOLLOW)
        guard input >= 0 else { throw fail(source.path) }
        defer { close(input) }
        _ = fcntl(input, F_NOCACHE, 1)
        let output = open(partial.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard output >= 0 else { throw fail(partial.path) }
        defer { close(output) }
        let digest = try stream(input, path: source.path, cancel: cancel) { buffer in
            var offset = 0
            while offset < buffer.count {
                let n = write(output, buffer.baseAddress! + offset, buffer.count - offset)
                if n < 0 { if errno == EINTR { continue }; throw fail(partial.path) }
                offset += n
            }
            progress(Int64(buffer.count))
        }
        // Make sure the data has really reached the drive.
        if fcntl(output, F_FULLFSYNC) != 0, fsync(output) != 0 { throw fail(partial.path) }
        return digest
    }

    private static func stream(_ fd: Int32, path: String, cancel: CancelToken, _ body: (UnsafeRawBufferPointer) throws -> Void) throws -> Data {
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: chunk, alignment: 16384)
        defer { buffer.deallocate() }
        var hasher = SHA256()
        while true {
            try cancel.check()
            let n = read(fd, buffer.baseAddress!, chunk)
            if n < 0 { if errno == EINTR { continue }; throw fail(path) }
            if n == 0 { break }
            let part = UnsafeRawBufferPointer(rebasing: buffer[0..<n])
            hasher.update(bufferPointer: part)
            try body(part)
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
        var s = stat()
        return lstat(url.path, &s) == 0 && (s.st_flags & 0x4000_0000) != 0
    }
}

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
