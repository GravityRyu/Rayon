//
//  SFTPSession.swift
//  RayonSSH
//
//  An SFTP session on a connection: listing, and recursive upload,
//  download and delete, over Citadel's SFTP client. Transfers report each file's progress and stop between
//  chunks when the caller's task is cancelled.
//

@preconcurrency import Citadel
import Darwin
import Foundation
import NIOCore
#if os(macOS)
    import Synchronization
#endif

/// One directory entry, as the server's `lstat` describes it.
public struct SFTPEntry: Sendable, Hashable {
    public let name: String
    public let size: Int64?
    public let permissions: UInt32?
    public let modificationDate: Date?
    public let ownerUID: UInt32
    public let ownerGID: UInt32

    public init(name: String, attributes: SFTPFileAttributes = .none) {
        self.name = name
        size = attributes.size.map { Int64(clamping: $0) }
        permissions = attributes.permissions
        modificationDate = attributes.accessModificationTime?.modificationTime
        ownerUID = attributes.uidgid?.userId ?? 0
        ownerGID = attributes.uidgid?.groupId ?? 0
    }

    public init(name: String, size: Int64?, permissions: UInt32?, modificationDate: Date?, ownerUID: UInt32 = 0, ownerGID: UInt32 = 0) {
        self.name = name
        self.size = size
        self.permissions = permissions
        self.modificationDate = modificationDate
        self.ownerUID = ownerUID
        self.ownerGID = ownerGID
    }

    private var fileType: UInt32? { permissions.map { $0 & 0o170000 } }
    public var isDirectory: Bool { fileType == 0o040000 }
    public var isLink: Bool { fileType == 0o120000 }

    /// "drwxr-xr-x", as `ls -l` prints the mode.
    public var permissionDescription: String {
        guard let permissions else { return "" }
        let kind: Character = isDirectory ? "d" : isLink ? "l" : "-"
        let bits = "rwxrwxrwx"
        return String(kind) + String(bits.enumerated().map { index, flag in
            permissions & (1 << (8 - index)) != 0 ? flag : "-"
        })
    }
}

/// A transfer's progress for the file it is on.
public struct SFTPProgress: Sendable, Equatable {
    public var file: String
    public var completed: Int64
    public var total: Int64
    public var bytesPerSecond: Int
}

/// Thrown by `SFTPSession.readBytes` when a remote file exceeds `maxBytes`.
public struct SFTPByteLimitExceeded: Error, Equatable, Sendable {
    public let bytes: Int64

    public init(bytes: Int64) {
        self.bytes = bytes
    }
}

public struct SFTPSession: Sendable {
    /// What one request carries: Citadel cuts writes into 32,000-byte
    /// messages, so a chunk is one message.
    private static let chunkSize = 32000
    /// Requests sent before the first is answered, so a transfer waits
    /// for the round trip once per window rather than once per chunk.
    private static let requestsInFlight = 16
    /// How deep a download descends into folders, as libssh2's did.
    private static let maxDepth = 32

    let client: SFTPClient

    public var isActive: Bool { client.isActive }

    public func close() async {
        try? await client.close()
    }

    public func createDirectory(at path: String) async throws {
        try await client.createDirectory(atPath: path)
    }

    public func rename(_ path: String, to newPath: String) async throws {
        try await client.rename(at: path, to: newPath)
    }

    /// What went wrong, as the server put it when it said.
    public static func describe(_ error: Error) -> String {
        if let status = error as? SFTPMessage.Status { return status.message }
        if case let SFTPError.errorStatus(status) = error { return status.message }
        if let error = error as? SSHError { return error.localizedDescription }
        return SSHTransport.describe(error)
    }

    /// The entries of a directory, without "." and "..", and without
    /// names no file can have: a server that lists "../../.zshrc" would
    /// have a download write outside the folder it goes to (CVE-2019-6111).
    public func entries(at path: String) async throws -> [SFTPEntry] {
        try await client.listDirectory(atPath: path)
            .flatMap(\.components)
            .filter { Self.isFileName($0.filename) }
            .map { SFTPEntry(name: $0.filename, attributes: $0.attributes) }
    }

    /// Whether `name` is one path component. Control characters are out:
    /// URL drops a NUL, so "..\0" would become "..".
    static func isFileName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/")
            && !name.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }

    public func entry(at path: String) async throws -> SFTPEntry {
        try await SFTPEntry(name: (path as NSString).lastPathComponent, attributes: client.getAttributes(at: path))
    }

    /// Copies a local file or folder into `directory`. Links to files
    /// inside a folder are copied as the files; links to folders are left
    /// out, since they can lead back up.
    public func upload(_ local: URL, toDirectory directory: String, progress: @escaping @Sendable (SFTPProgress) -> Void) async throws {
        let remote = (directory as NSString).appendingPathComponent(local.lastPathComponent)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: local.path, isDirectory: &isDirectory) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: local.path])
        }
        // New files and folders get the local permission bits (less the
        // server's umask), as scp and sftp -p do; existing ones keep theirs.
        let mode = (try? FileManager.default.attributesOfItem(atPath: local.path)[.posixPermissions] as? NSNumber)?
            .map { $0.uint32Value & 0o777 }
        if isDirectory.boolValue {
            let created = (try? await client.getAttributes(at: remote)) == nil
            if created {
                // Writable while its contents go in, as OpenSSH's sftp
                // makes it: a read-only folder gets its mode after.
                try await client.createDirectory(atPath: remote, attributes: Self.attributes(mode.map { $0 | 0o700 }))
            }
            for child in try FileManager.default.contentsOfDirectory(at: local, includingPropertiesForKeys: [.isSymbolicLinkKey]) {
                try Task.checkCancellation()
                if try child.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true,
                   (try? child.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != false
                { continue }
                try await upload(child, toDirectory: remote, progress: progress)
            }
            if created, let mode, mode & 0o700 != 0o700, let made = try await client.getAttributes(at: remote).permissions {
                try await client.setAttributes(at: remote, to: Self.attributes(made & 0o7777 & ~(0o700 & ~mode)))
            }
            return
        }
        let handle = try FileHandle(forReadingFrom: local)
        defer { try? handle.close() }
        let total = Int64((try? FileManager.default.attributesOfItem(atPath: local.path)[.size] as? NSNumber)??.int64Value ?? 0)
        var meter: TransferMeter? = TransferMeter(file: local.lastPathComponent, total: total, report: progress)
        try await writeChunks(to: remote, attributes: Self.attributes(mode), meter: &meter) {
            guard let data = try handle.read(upToCount: Self.chunkSize), !data.isEmpty else { return nil }
            return ByteBuffer(data: data)
        }
    }

    /// Reads up to `maxBytes` of `remote` directly into memory, failing
    /// before opening when `stat` already exceeds the cap and aborting
    /// mid-stream if the file grows past `maxBytes`.
    public func readBytes(at remote: String, maxBytes: Int64) async throws -> Data {
        let attributes = try await client.getAttributes(at: remote)
        if SFTPEntry(name: "", attributes: attributes).isDirectory {
            throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: remote])
        }
        if let size = attributes.size.map({ Int64(clamping: $0) }), size > maxBytes {
            throw SFTPByteLimitExceeded(bytes: size)
        }
        return try await client.withFile(filePath: remote, flags: .read) { file in
            var output = Data()
            if let size = attributes.size, size > 0 {
                output.reserveCapacity(Int(min(size, UInt64(maxBytes))))
            }
            let maxWindow = if let size = attributes.size, size > 0 {
                min(Self.requestsInFlight, Int((size + UInt64(Self.chunkSize) - 1) / UInt64(Self.chunkSize)) + 1)
            } else {
                1
            }
            var reads: [Task<ByteBuffer, Error>] = []
            do {
                var requested: UInt64 = 0
                while true {
                    while reads.count < maxWindow {
                        let from = requested
                        reads.append(Task { try await Self.read(file, from: from) })
                        requested += UInt64(Self.chunkSize)
                    }
                    try Task.checkCancellation()
                    let chunk = try await reads.removeFirst().value
                    let nextCount = Int64(output.count) + Int64(chunk.readableBytes)
                    if nextCount > maxBytes {
                        for read in reads { read.cancel(); _ = await read.result }
                        throw SFTPByteLimitExceeded(bytes: nextCount)
                    }
                    output.append(contentsOf: chunk.readableBytesView)
                    if chunk.readableBytes < Self.chunkSize { break }
                }
                for read in reads { read.cancel(); _ = await read.result }
                return output
            } catch {
                for read in reads { read.cancel(); _ = await read.result }
                throw error
            }
        }
    }

    /// Replaces `remote` with `data` directly from memory without staging a
    /// local temporary file, preserving read-only overwrite handling.
    public func writeBytes(_ data: Data, to remote: String) async throws {
        var buffer = ByteBuffer(data: data)
        var meter: TransferMeter?
        try await writeChunks(to: remote, attributes: .none, meter: &meter) {
            guard buffer.readableBytes > 0 else { return nil }
            return buffer.readSlice(length: min(Self.chunkSize, buffer.readableBytes))
        }
    }

    private func writeChunks(
        to remote: String,
        attributes: SFTPFileAttributes,
        meter: inout TransferMeter?,
        nextChunk: () throws -> ByteBuffer?
    ) async throws {
        let (file, readOnly) = try await openForUpload(remote, attributes: attributes)
        // Each write with the offsets it starts and ends at, oldest first.
        // The writes run concurrently and may reach the server out of order.
        var writes: [(Task<Void, Error>, start: UInt64, end: UInt64)] = []
        // Where everything before has been written.
        var written: UInt64 = 0
        do {
            var offset: UInt64 = 0
            while let chunk = try nextChunk(), chunk.readableBytes > 0 {
                try Task.checkCancellation()
                if writes.count >= Self.requestsInFlight {
                    let (write, _, end) = writes.removeFirst()
                    try await write.value
                    written = end
                    meter?.advance(to: Int64(end))
                }
                let at = offset
                offset += UInt64(chunk.readableBytes)
                writes.append((Task { try await file.write(chunk, at: at) }, at, offset))
            }
            while !writes.isEmpty {
                let (write, _, end) = writes.removeFirst()
                try await write.value
                written = end
                meter?.advance(to: Int64(end))
            }
            meter?.finish(at: Int64(written))
            try await file.close()
        } catch {
            for (write, start, end) in writes {
                write.cancel()
                let succeeded = (try? await write.value) != nil
                if succeeded, start == written { written = end }
            }
            // A later write that landed after an earlier one failed would
            // leave a hole of zeros: the file ends where it is whole.
            var size = SFTPFileAttributes()
            size.size = written
            try? await file.setAttributes(to: size)
            try? await file.close()
            if let readOnly { try? await client.setAttributes(at: remote, to: Self.attributes(readOnly)) }
            throw error
        }
        // A read-only file written over is read-only again.
        if let readOnly { try await client.setAttributes(at: remote, to: Self.attributes(readOnly)) }
    }

    /// Opens `remote` to be written over. An existing read-only file of
    /// this user's is made writable for it; its mode is returned to be
    /// put back once it is written.
    private func openForUpload(_ remote: String, attributes: SFTPFileAttributes) async throws -> (SFTPFile, readOnly: UInt32?) {
        let flags: SFTPOpenFileFlags = [.write, .create, .truncate]
        do {
            return try await (client.openFile(filePath: remote, flags: flags, attributes: attributes), nil)
        } catch {
            guard let existing = try? await client.getAttributes(at: remote).permissions.map({ $0 & 0o7777 }),
                  existing & 0o200 == 0,
                  (try? await client.setAttributes(at: remote, to: Self.attributes(existing | 0o200))) != nil
            else { throw error }
            do {
                return try await (client.openFile(filePath: remote, flags: flags, attributes: attributes), existing)
            } catch {
                try? await client.setAttributes(at: remote, to: Self.attributes(existing))
                throw error
            }
        }
    }

    private static func attributes(_ permissions: UInt32?) -> SFTPFileAttributes {
        var attributes = SFTPFileAttributes()
        attributes.permissions = permissions
        return attributes
    }

    /// Copies a remote file or folder to `local`, which must not exist.
    /// Links to files inside a folder are copied as the files; links to
    /// folders are left out, since they can lead back up.
    public func download(_ remote: String, to local: URL, progress: @escaping @Sendable (SFTPProgress) -> Void) async throws {
        #if os(macOS)
            try await download([(remote, local)], onItemCompleted: { _ in }, progress: progress)
        #else
            try await downloadSerially(remote, to: local, progress: progress)
        #endif
    }

    /// iOS visits one file at a time in listing order, with the usual read-ahead window.
    func downloadSerially(_ remote: String, to local: URL, progress: @escaping @Sendable (SFTPProgress) -> Void) async throws {
        var pending = [DownloadItem(remote: remote, local: local, depth: 0, root: 0)]
        while let item = pending.popLast() {
            let children = try await download(item, requestLimit: Self.requestsInFlight, progress: progress)
            pending.append(contentsOf: children.reversed())
        }
    }

    #if os(macOS)
        /// A shared limit covers the selected items and every folder below them.
        /// Reports how many selected items have completed and follows one file's
        /// byte progress at a time. An interrupted file is removed.
        public func download(
            _ items: [(remote: String, local: URL)],
            onItemCompleted: @escaping @Sendable (Int) async -> Void,
            progress: @escaping @Sendable (SFTPProgress) -> Void
        ) async throws {
            let workers = 4
            var pending = items.enumerated().reversed().map { root, item in
                DownloadItem(remote: item.remote, local: item.local, depth: 0, root: root)
            }
            var remaining = Array(repeating: 1, count: items.count)
            var completed = 0
            var active = 0
            var requestLimit = items.count == 1 ? Self.requestsInFlight * workers : Self.requestsInFlight
            // Keep the progress display on one file until it finishes.
            let displayedFile = Mutex<URL?>(nil)
            try await withThrowingTaskGroup(of: (DownloadItem, [DownloadItem]).self) { group in
                while !pending.isEmpty || active > 0 {
                    while active < workers, let item = pending.popLast() {
                        let limit = requestLimit
                        guard group.addTaskUnlessCancelled(operation: {
                            let children = try await download(item, requestLimit: limit) { update in
                                let shouldReport = displayedFile.withLock { file in
                                    if file == nil {
                                        file = item.local
                                    }
                                    return file == item.local
                                }
                                if shouldReport {
                                    progress(update)
                                }
                            }
                            return (item, children)
                        }) else { throw CancellationError() }
                        active += 1
                    }
                    guard let (item, children) = try await group.next() else { break }
                    displayedFile.withLock { file in
                        if file == item.local {
                            file = nil
                        }
                    }
                    active -= 1
                    if !children.isEmpty {
                        requestLimit = Self.requestsInFlight
                    }
                    pending.append(contentsOf: children.reversed())
                    remaining[item.root] += children.count - 1
                    if remaining[item.root] == 0 {
                        completed += 1
                        await onItemCompleted(completed)
                    }
                }
            }
            try Task.checkCancellation()
        }
    #endif

    private struct DownloadItem: Sendable {
        let remote: String
        let local: URL
        let depth: Int
        let root: Int
    }

    private func download(
        _ item: DownloadItem,
        requestLimit: Int,
        progress: @escaping @Sendable (SFTPProgress) -> Void
    ) async throws -> [DownloadItem] {
        try Task.checkCancellation()
        let attributes = try await client.getAttributes(at: item.remote)
        if SFTPEntry(name: "", attributes: attributes).isDirectory {
            guard item.depth < Self.maxDepth else {
                throw CocoaError(.fileReadUnknown, userInfo: [
                    NSLocalizedDescriptionKey: String(localized: "\(item.remote) is more than \(Self.maxDepth) folders deep.", bundle: .module),
                ])
            }
            if item.depth == 0 {
                try FileManager.default.createDirectory(at: item.local.deletingLastPathComponent(), withIntermediateDirectories: true)
            }
            guard mkdir(item.local.path, 0o777) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: item.local.path])
            }
            var children: [DownloadItem] = []
            var names = SFTPDownloadNames(in: item.local)
            for entry in try await entries(at: item.remote) {
                try Task.checkCancellation()
                let path = (item.remote as NSString).appendingPathComponent(entry.name)
                // The listing describes a link itself; what it points to decides.
                if entry.isLink, await (try? self.entry(at: path))?.isDirectory != false {
                    continue
                }
                let child = item.local.appendingPathComponent(entry.name)
                // However URL reads the name, the file lands in this folder.
                guard child.lastPathComponent == entry.name,
                      child.deletingLastPathComponent().standardizedFileURL.path == item.local.standardizedFileURL.path
                else { continue }
                children.append(DownloadItem(remote: path, local: names.reserve(entry.name), depth: item.depth + 1, root: item.root))
            }
            return children
        }
        // Two remote names may resolve to the same path on this volume.
        let descriptor = open(item.local.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o666)
        guard descriptor >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: item.local.path])
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var complete = false
        defer {
            if !complete {
                var opened = stat()
                var named = stat()
                // A retry or another process may have replaced this path.
                if fstat(descriptor, &opened) == 0, lstat(item.local.path, &named) == 0,
                   opened.st_dev == named.st_dev, opened.st_ino == named.st_ino
                {
                    _ = unlink(item.local.path)
                }
                try? handle.close()
            }
        }
        let file = try await client.openFile(filePath: item.remote, flags: .read)
        var meter = TransferMeter(file: item.local.lastPathComponent, total: Int64(clamping: attributes.size ?? 0), report: progress)
        // Reads ahead of the one being written, oldest first.
        var reads: [Task<ByteBuffer, Error>] = []
        var offset: UInt64 = 0
        do {
            var requested: UInt64 = 0
            while true {
                // Use the advertised size to avoid a window of reads past EOF.
                // Continue reading if the server did not report a size or the file grew.
                let lastRequest = attributes.size.map { max($0, offset) } ?? UInt64.max
                while reads.count < requestLimit, requested <= lastRequest {
                    let from = requested
                    reads.append(Task {
                        try Task.checkCancellation()
                        return try await Self.read(file, from: from)
                    })
                    requested += UInt64(Self.chunkSize)
                }
                try Task.checkCancellation()
                let chunk = try await reads.removeFirst().value
                try Task.checkCancellation()
                try handle.write(contentsOf: chunk.readableBytesView)
                offset += UInt64(chunk.readableBytes)
                meter.advance(to: Int64(offset))
                // Only the end of the file answers short.
                if chunk.readableBytes < Self.chunkSize {
                    break
                }
            }
            for read in reads {
                read.cancel()
            }
            for read in reads {
                _ = await read.result
            }
        } catch {
            for read in reads {
                read.cancel()
            }
            for read in reads {
                _ = await read.result
            }
            try? await file.close()
            throw error
        }
        try await file.close()
        try Task.checkCancellation()
        try handle.close()
        complete = true
        meter.finish(at: Int64(offset))
        return []
    }

    /// The chunk at `offset`, whole unless the file ends in it: a server
    /// may answer a read with fewer bytes than asked for.
    private static func read(_ file: SFTPFile, from offset: UInt64) async throws -> ByteBuffer {
        var chunk = try await file.read(from: offset, length: UInt32(chunkSize))
        while chunk.readableBytes > 0, chunk.readableBytes < chunkSize {
            var more = try await file.read(from: offset + UInt64(chunk.readableBytes), length: UInt32(chunkSize - chunk.readableBytes))
            guard more.readableBytes > 0 else { break }
            chunk.writeBuffer(&more)
        }
        return chunk
    }

    /// Deletes a remote file, link or folder with everything in it.
    /// A link is removed itself, never what it points to.
    public func removeItem(at path: String, onItem: @escaping @Sendable (String) -> Void) async throws {
        let entry = try await SFTPEntry(name: (path as NSString).lastPathComponent, attributes: client.getLinkAttributes(at: path))
        onItem(path)
        guard entry.isDirectory else {
            try await client.remove(at: path)
            return
        }
        for child in try await entries(at: path) {
            try Task.checkCancellation()
            let childPath = (path as NSString).appendingPathComponent(child.name)
            if child.isDirectory {
                try await removeItem(at: childPath, onItem: onItem)
            } else {
                onItem(childPath)
                try await client.remove(at: childPath)
            }
        }
        try await client.rmdir(at: path)
    }
}

/// Reports a file's progress at up to 20 Hz, always delivering the initial
/// 0-byte event and the final completion event.
struct TransferMeter: Sendable {
    static let minInterval: Duration = .milliseconds(50)

    let file: String
    let total: Int64
    let report: @Sendable (SFTPProgress) -> Void
    let started: ContinuousClock.Instant
    private var lastReportedAt: ContinuousClock.Instant
    private var lastReportedBytes: Int64 = 0

    init(
        file: String,
        total: Int64,
        now: ContinuousClock.Instant = .now,
        report: @escaping @Sendable (SFTPProgress) -> Void
    ) {
        self.file = file
        self.total = total
        self.report = report
        started = now
        lastReportedAt = now
        report(SFTPProgress(file: file, completed: 0, total: total, bytesPerSecond: 0))
    }

    mutating func advance(to completed: Int64, now: ContinuousClock.Instant = .now) {
        let isComplete = total > 0 && completed >= total
        guard isComplete || now - lastReportedAt >= Self.minInterval else { return }
        emit(completed: completed, now: now)
    }

    mutating func finish(at completed: Int64, now: ContinuousClock.Instant = .now) {
        guard completed != lastReportedBytes else { return }
        emit(completed: completed, now: now)
    }

    private mutating func emit(completed: Int64, now: ContinuousClock.Instant) {
        lastReportedAt = now
        lastReportedBytes = completed
        let elapsed = now - started
        let seconds = max(Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18, 0.001)
        report(SFTPProgress(
            file: file,
            completed: completed,
            total: max(total, completed),
            bytesPerSecond: Int(Double(completed) / seconds)
        ))
    }
}
