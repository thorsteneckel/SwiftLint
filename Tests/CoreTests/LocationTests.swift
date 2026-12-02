import Foundation
import SourceKittenFramework
import SwiftSyntax
import Testing

@testable import SwiftLintCore

private final class SnapshotResult: @unchecked Sendable {
    private let lock = NSLock()
    private var value: (Int?, Int?)?

    func store(_ result: (Int?, Int?)) {
        lock.withLock { value = result }
    }

    func load() -> (Int?, Int?)? {
        lock.withLock { value }
    }
}

@Suite
struct LocationTests {
    @Test(arguments: [
        ("if\n    ready {}", 7, 7, 2, 5),
        ("if\r    ready {}", 7, 7, 2, 5),
        ("if\r\n    ready {}", 8, 8, 2, 5),
        ("a\r\n😀e\u{301}x!", 10, 7, 2, 5),
        ("a\r\nb\rc\nx!", 7, 7, 4, 1),
        ("a\r\n\r\nx!", 5, 5, 3, 1),
        ("#sourceLocation(file: \"virtual.swift\", line: 42)\r\nlet x = 0", 50, 50, 2, 1),
    ])
    func offsetFormsUseTheSamePhysicalLocation(
        source: String, byteOffset: Int, utf16Offset: Int, line: Int, column: Int
    ) {
        let file = SwiftLintFile(contents: source)
        let locations = [
            Location(file: file, byteOffset: ByteCount(byteOffset)),
            Location(file: file, position: AbsolutePosition(utf8Offset: byteOffset)),
            Location(file: file, characterOffset: utf16Offset),
        ]
        for location in locations {
            #expect(location.line == line)
            #expect(location.character == column)
        }
    }

    @Test(arguments: [
        (0, 1, 1),
        (1, 1, 2),
        (2, 1, 3),
        (3, 2, 1),
    ])
    func offsetsOnCRLFRemainOnThePhysicalLineUntilThePairEnds(offset: Int, line: Int, column: Int) {
        let file = SwiftLintFile(contents: "a\r\nx")
        let byteLocation = Location(file: file, byteOffset: ByteCount(offset))
        let characterLocation = Location(file: file, characterOffset: offset)
        #expect(byteLocation.line == line)
        #expect(byteLocation.character == column)
        #expect(characterLocation.line == line)
        #expect(characterLocation.character == column)
    }

    @Test
    func characterOffsetsInsideASurrogatePairRemainUTF16Offsets() {
        let file = SwiftLintFile(contents: "a\r\n😀x")
        let location = Location(file: file, characterOffset: 4)
        #expect(location.line == 2)
        #expect(location.character == 2)
    }

    @Test(arguments: ["", "a", "a\r\n", "a\r\nx"])
    func preservesExistingUnmappedEndOfFileLocations(source: String) {
        let file = SwiftLintFile(contents: source)
        let byteLocation = Location(file: file, byteOffset: ByteCount(source.utf8.count))
        let characterLocation = Location(file: file, characterOffset: source.utf16.count)
        #expect(byteLocation.line == nil)
        #expect(byteLocation.character == nil)
        #expect(characterLocation.line == nil)
        #expect(characterLocation.character == nil)
    }

    @Test
    func cachedLineMapIsInvalidatedAfterWriteAndAppend() {
        let file = SwiftLintFile(contents: "a\r\nx")
        #expect(Location(file: file, characterOffset: 3).line == 2)

        file.write("a\r\nb\r\nx")
        let afterWrite = Location(file: file, characterOffset: 6)
        #expect(afterWrite.line == 3)
        #expect(afterWrite.character == 1)

        file.write("a\r")
        #expect(Location(file: file, characterOffset: 0).line == 1)
        file.append("\nx")
        let afterAppend = Location(file: file, characterOffset: 3)
        #expect(afterAppend.line == 2)
        #expect(afterAppend.character == 1)
    }

    @Test
    func mapsStayPairedWithTheirStringViewSnapshots() {
        let file = SwiftLintFile(contents: "abc\r\nx")
        let oldView = file.stringView
        let oldMap = file.physicalLineMap(for: oldView)
        #expect(oldMap.location(forUTF16Offset: 5)?.line == 2)
        #expect(oldMap.location(forUTF16Offset: 5)?.character == 1)

        // SourceKitten's public setter invalidates its StringView but not SwiftLint's FileCache.
        file.file.contents = "a\r\nbcx"
        let current = Location(file: file, characterOffset: 5)
        #expect(current.line == 2)
        #expect(current.character == 3)

        let oldMapAgain = file.physicalLineMap(for: oldView)
        #expect(oldMapAgain.location(forUTF16Offset: 5)?.line == 2)
        #expect(oldMapAgain.location(forUTF16Offset: 5)?.character == 1)
        let currentAgain = Location(file: file, characterOffset: 5)
        #expect(currentAgain.line == 2)
        #expect(currentAgain.character == 3)
    }

    @Test
    func oldSnapshotRemainsUsableAfterAnotherThreadInvalidatesTheCache() {
        let file = SwiftLintFile(contents: "abc\r\nx")
        let snapshotCaptured = DispatchSemaphore(value: 0)
        let resumeOldReader = DispatchSemaphore(value: 0)
        let readerFinished = DispatchSemaphore(value: 0)
        let result = SnapshotResult()
        DispatchQueue.global().async {
            defer { readerFinished.signal() }
            let oldView = file.stringView
            snapshotCaptured.signal()
            guard resumeOldReader.wait(timeout: .now() + 5) == .success else {
                return
            }
            let location = file.physicalLineMap(for: oldView).location(forUTF16Offset: 5)
            result.store((location?.line, location?.character))
        }
        defer { resumeOldReader.signal() }

        guard snapshotCaptured.wait(timeout: .now() + 5) == .success else {
            Issue.record("The old snapshot was not captured in time")
            return
        }
        file.write("a\r\nbcx")
        let current = Location(file: file, characterOffset: 5)
        #expect(current.line == 2)
        #expect(current.character == 3)

        resumeOldReader.signal()
        guard readerFinished.wait(timeout: .now() + 5) == .success else {
            Issue.record("The old snapshot reader did not finish in time")
            return
        }
        let old = result.load()
        #expect(old?.0 == 2)
        #expect(old?.1 == 1)
        let currentAgain = Location(file: file, characterOffset: 5)
        #expect(currentAgain.line == 2)
        #expect(currentAgain.character == 3)
    }
}
