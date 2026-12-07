import Foundation
import XCTest
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
@testable import TreeSitterEvidenceValidator

final class QueryInputTests: XCTestCase {
    func testReadsOnlyBoundedRegularFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("query")
        let link = directory.appendingPathComponent("link")
        let fifo = directory.appendingPathComponent("fifo")
        try Data("(object)".utf8).write(to: file)
        XCTAssertEqual(try QueryInput.read(path: file.path), Data("(object)".utf8))
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertThrowsError(try QueryInput.read(path: link.path))
        #if canImport(Darwin) || canImport(Glibc)
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        XCTAssertThrowsError(try QueryInput.read(path: fifo.path))
        #endif
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(QueryInput.maximumBytes + 1))
        try handle.close()
        XCTAssertThrowsError(try QueryInput.read(path: file.path))
    }
}
