//
//  SFTPSessionTests.swift
//  RayonSSHTests
//
//  SFTP against a server whose listings the test makes up.
//

import Foundation
import os
@testable import RayonSSH
import XCTest

final class SFTPSessionTests: XCTestCase {
    private func withSFTP(
        _ tree: FixedTreeSFTP,
        _ body: (SFTPSession) async throws -> Void
    ) async throws {
        let server = try await TestSSHServer.start(sftp: tree)
        let connection = try await server.connect()
        let sftp = try await connection.openSFTP()
        do {
            try await body(sftp)
        } catch {
            await sftp.close()
            await connection.close()
            await server.stop()
            throw error
        }
        await sftp.close()
        await connection.close()
        await server.stop()
    }

    /// Each listing closes the folder it opened: OpenSSH's sftp-server
    /// holds a few hundred handles, so browsing for a while ran it out.
    func testAListingClosesItsFolder() async throws {
        let tree = FixedTreeSFTP(["/home": [("notes.txt", "hello")]])
        try await withSFTP(tree) { sftp in
            for _ in 0 ..< 20 {
                let entries = try await sftp.entries(at: "/home")
                XCTAssertEqual(entries.map(\.name), ["notes.txt"])
            }
            // Asked while the session is open: closing it frees them all.
            XCTAssertEqual(tree.openedFolders.count, 20)
            XCTAssertEqual(tree.openFolderHandles, 0, "listings left folder handles open")
        }
    }

    /// Deleting asks the server about the item itself (lstat): listing
    /// its parent to find it cost a listing of a folder that may be huge.
    func testDeletingAFolderDoesNotListItsParent() async throws {
        let tree = FixedTreeSFTP([
            "/home": [("sub", nil), ("other.txt", "x")],
            "/home/sub": [("a.txt", "a")],
        ])
        try await withSFTP(tree) { sftp in
            try await sftp.removeItem(at: "/home/sub") { _ in }
        }
        XCTAssertEqual(tree.openedFolders, ["/home/sub"])
        XCTAssertEqual(tree.removedPaths, ["/home/sub/a.txt", "/home/sub"])
    }

    /// A server's listing decides the names a download writes: one that
    /// lists "../escaped", "a/b" or "..\\0" (which URL reads as "..") must not reach outside the folder the
    /// download goes to (CVE-2019-6111).
    func testADownloadStaysInsideItsFolder() async throws {
        let tree = FixedTreeSFTP([
            "/srv": [("../escaped", "evil"), ("a/b", "evil"), ("", "evil"), ("..\u{0}", "evil"), ("a\u{1}b", "evil"), ("tab\t", "evil"), (".", nil), ("..", nil), ("kept.txt", "kept")],
        ])
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let destination = scratch.appendingPathComponent("srv")
        try await withSFTP(tree) { sftp in
            let names = try await sftp.entries(at: "/srv").map(\.name)
            XCTAssertEqual(names, ["kept.txt"])
            try await sftp.download("/srv", to: destination) { _ in }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.appendingPathComponent("escaped").path), "wrote outside the folder")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: scratch.path), ["srv"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), ["kept.txt"])
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("kept.txt"), encoding: .utf8), "kept")
    }

    func testSerialDownloadFinishesNestedFilesInListingOrder() async throws {
        let payload = String(repeating: "abcdefgh", count: 80000)
        let tree = FixedTreeSFTP([
            "/srv": [("first", "one"), ("folder", nil), ("last", "three")],
            "/srv/folder": [("second", payload)],
        ])
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let destination = scratch.appendingPathComponent("srv")
        let starts = OSAllocatedUnfairLock<[String]>(initialState: [])
        try await withSFTP(tree) { sftp in
            try await sftp.downloadSerially("/srv", to: destination) { update in
                if update.completed == 0 {
                    starts.withLock { $0.append(update.file) }
                }
            }
            XCTAssertEqual(tree.peakOpenFileHandles, 1)
            XCTAssertEqual(tree.openFileHandles, 0)
        }
        XCTAssertEqual(starts.withLock { $0 }, ["first", "second", "last"])
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("folder/second"), encoding: .utf8), payload)
    }

    #if os(macOS)
        func testBatchAndNestedDownloadsShareTheWorkerLimit() async throws {
            let listing = (0 ..< 8).map { index in ("file-\(index)", Optional("content-\(index)")) }
            let tree = FixedTreeSFTP(
                ["/srv": [("folder", nil), ("standalone", "other")], "/srv/folder": listing],
                readDelay: .milliseconds(50)
            )
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: scratch) }
            let folder = scratch.appendingPathComponent("folder")
            let standalone = scratch.appendingPathComponent("standalone")
            let events = OSAllocatedUnfairLock<[Int]>(initialState: [])
            try await withSFTP(tree) { sftp in
                try await sftp.download([("/srv/folder", folder), ("/srv/standalone", standalone)], onItemCompleted: { count in
                    events.withLock { $0.append(count) }
                }) { _ in }
                XCTAssertEqual(tree.peakOpenFileHandles, 4)
                XCTAssertEqual(tree.openFileHandles, 0)
            }
            XCTAssertEqual(events.withLock { $0 }, [1, 2])
            XCTAssertEqual(try String(contentsOf: standalone, encoding: .utf8), "other")
            for (name, contents) in listing {
                XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8), contents)
            }
        }
    #endif

    func testLargeDownloadKeepsRangesInOrderAndDoesNotOverwrite() async throws {
        let payload = (33 ..< 113).map { String(repeating: String(UnicodeScalar($0)!), count: 32000) }.joined() + "tail"
        let tree = FixedTreeSFTP(["/srv": [("large", payload), ("other", "new")]])
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: destination) }
        try await withSFTP(tree) { sftp in
            try await sftp.download("/srv/large", to: destination) { _ in }
            do {
                try await sftp.download("/srv/other", to: destination) { _ in }
                XCTFail("overwrote the previous download")
            } catch let error as NSError {
                XCTAssertEqual(error.domain, NSPOSIXErrorDomain)
                XCTAssertEqual(error.code, Int(EEXIST))
            }
        }
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), payload)
    }

    func testCancellingDownloadClosesItsHandle() async throws {
        let payload = String(repeating: "0123456789abcdef", count: 10000)
        let tree = FixedTreeSFTP(["/srv": [("large", payload)]], readDelay: .milliseconds(100))
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: destination) }
        try await withSFTP(tree) { sftp in
            let started = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let transfer = Task {
                defer { started.continuation.finish() }
                try await sftp.download("/srv/large", to: destination) { progress in
                    if progress.completed == 0 {
                        started.continuation.yield(())
                    }
                }
            }
            var iterator = started.stream.makeAsyncIterator()
            _ = await iterator.next()
            transfer.cancel()
            do {
                try await transfer.value
                XCTFail("expected cancellation")
            } catch is CancellationError {}
            XCTAssertEqual(tree.openFileHandles, 0)
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        }
    }

    func testNamesSkipExistingFilesAndDanglingLinksAndReservePendingNames() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let existing = folder.appendingPathComponent("notes.txt")
        let link = folder.appendingPathComponent("notes.2.txt")
        try Data("existing".utf8).write(to: existing)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "missing.txt")

        var names = SFTPDownloadNames(in: folder)
        XCTAssertEqual(names.reserve("notes.txt").lastPathComponent, "notes.3.txt")
        XCTAssertEqual(names.reserve("notes.txt").lastPathComponent, "notes.4.txt")
        XCTAssertEqual(names.reserve("README").lastPathComponent, "README")
        XCTAssertEqual(names.reserve("README").lastPathComponent, "README.2")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "existing")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), "missing.txt")
    }

    func testNestedNamesRespectDestinationVolumeCaseSensitivity() async throws {
        let tree = FixedTreeSFTP([
            "/srv": [("folder", nil)],
            "/srv/folder": [("A.txt", "uppercase"), ("a.txt", "lowercase")],
        ])
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let destination = scratch.appendingPathComponent("srv")
        defer { try? FileManager.default.removeItem(at: scratch) }
        try await withSFTP(tree) { sftp in
            try await sftp.download("/srv", to: destination) { _ in }
        }
        let folder = destination.appendingPathComponent("folder")
        let caseSensitive = try folder.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
            .volumeSupportsCaseSensitiveNames == true
        let second = caseSensitive ? "a.txt" : "a.2.txt"
        XCTAssertEqual(try Set(FileManager.default.contentsOfDirectory(atPath: folder.path)), ["A.txt", second])
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("A.txt"), encoding: .utf8), "uppercase")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(second), encoding: .utf8), "lowercase")
    }

    func testInMemoryReadAndWriteRoundTripAndEnforceByteCap() async throws {
        let payload = String(repeating: "0123456789abcdef", count: 5000) // 80 KB across multiple SFTP chunks
        let tree = FixedTreeSFTP(["/etc": [("app.conf", "initial")]])
        try await withSFTP(tree) { sftp in
            let initial = try await sftp.readBytes(at: "/etc/app.conf", maxBytes: 1024)
            XCTAssertEqual(String(data: initial, encoding: .utf8), "initial")

            try await sftp.writeBytes(Data(payload.utf8), to: "/etc/app.conf")
            let roundTripped = try await sftp.readBytes(at: "/etc/app.conf", maxBytes: 100_000)
            XCTAssertEqual(String(data: roundTripped, encoding: .utf8), payload)

            do {
                _ = try await sftp.readBytes(at: "/etc/app.conf", maxBytes: 1024)
                XCTFail("expected byte limit error")
            } catch let error as SFTPByteLimitExceeded {
                XCTAssertEqual(error.bytes, Int64(payload.utf8.count))
            }
            XCTAssertEqual(tree.openFileHandles, 0, "in-memory reads and writes must close every handle")
        }
    }

    func testTransferMeterThrottlesTo20HzAndDeliversInitialAndFinalEvents() {
        let events = OSAllocatedUnfairLock<[SFTPProgress]>(initialState: [])
        let t0 = ContinuousClock.now
        var meter = TransferMeter(file: "archive.tar", total: 100_000, now: t0) { progress in
            events.withLock { $0.append(progress) }
        }
        // Burst within < 50 ms is suppressed.
        meter.advance(to: 10_000, now: t0.advanced(by: .milliseconds(10)))
        meter.advance(to: 20_000, now: t0.advanced(by: .milliseconds(30)))
        meter.advance(to: 30_000, now: t0.advanced(by: .milliseconds(49)))
        XCTAssertEqual(events.withLock { $0.map(\.completed) }, [0])

        // At 50 ms it emits; subsequent < 50 ms ticks wait until completion.
        meter.advance(to: 40_000, now: t0.advanced(by: .milliseconds(50)))
        meter.advance(to: 80_000, now: t0.advanced(by: .milliseconds(70)))
        meter.finish(at: 100_000, now: t0.advanced(by: .milliseconds(85)))
        XCTAssertEqual(events.withLock { $0.map(\.completed) }, [0, 40_000, 100_000])
    }
}
