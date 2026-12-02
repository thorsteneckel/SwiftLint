import SwiftSyntax
import Testing

@testable import SwiftLintCore

@Suite
struct RegionUTF16Tests {
    private func region(startLine: Int, startColumn: Int?, endLine: Int, endColumn: Int?) -> Region {
        Region(
            start: Location(file: nil, line: startLine, character: startColumn),
            end: Location(file: nil, line: endLine, character: endColumn),
            disabledRuleIdentifiers: ["return_arrow_whitespace"]
        )
    }

    @Test
    func convertsUTF16EndpointsToUTF8Offsets() throws {
        let file = SwiftLintFile(contents: "a😀b")
        let range = try #require(region(startLine: 1, startColumn: 4, endLine: 1, endColumn: 4)
            .toSourceRange(locationConverter: file.locationConverter))
        #expect(range.start.offset == 5)
        #expect(range.end.offset == 5)
    }

    @Test
    func handlesEndpointsInsideASurrogatePairWithoutExpandingTheRegion() throws {
        let file = SwiftLintFile(contents: "a😀b")
        let startInside = try #require(region(startLine: 1, startColumn: 3, endLine: 1, endColumn: 4)
            .toSourceRange(locationConverter: file.locationConverter))
        let endInside = try #require(region(startLine: 1, startColumn: 2, endLine: 1, endColumn: 3)
            .toSourceRange(locationConverter: file.locationConverter))
        #expect(startInside.start.offset == 5)
        #expect(startInside.end.offset == 5)
        #expect(endInside.start.offset == 1)
        #expect(endInside.end.offset == 1)
        #expect(region(startLine: 1, startColumn: 3, endLine: 1, endColumn: 3)
            .toSourceRange(locationConverter: file.locationConverter) == nil)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func mapsWholeLineSentinelsWithoutIncludingTheNextLine(newline: String) throws {
        let file = SwiftLintFile(contents: "a" + newline + "b")
        let range = try #require(region(startLine: 1, startColumn: nil, endLine: 1, endColumn: .max - 1)
            .toSourceRange(locationConverter: file.locationConverter))
        #expect(range.start.offset == 0)
        #expect(range.end.offset == 1 + newline.utf8.count - 1)
        #expect(range.end.offset < ("a" + newline).utf8.count)
    }

    @Test
    func preservesLongColumnsAndEndOfFileSentinel() throws {
        let contents = String(repeating: "a", count: 1_500) + "x"
        let file = SwiftLintFile(contents: contents)
        let range = try #require(region(startLine: 1, startColumn: 1_501, endLine: .max, endColumn: .max)
            .toSourceRange(locationConverter: file.locationConverter))
        #expect(range.start.offset == 1_500)
        #expect(range.end.offset == contents.utf8.count)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func mapsEndBeforeLineStartAndOversizedStartToNextLine(newline: String) throws {
        let contents = "a" + newline + "b"
        let file = SwiftLintFile(contents: contents)
        for endColumn: Int? in [nil, 0, -1] {
            let range = try #require(region(startLine: 1, startColumn: nil, endLine: 2, endColumn: endColumn)
                .toSourceRange(locationConverter: file.locationConverter))
            #expect(range.end.offset == ("a" + newline).utf8.count - 1)
        }
        let startsAfterFirstLine = try #require(region(startLine: 1, startColumn: .max, endLine: 2, endColumn: .max)
            .toSourceRange(locationConverter: file.locationConverter))
        #expect(startsAfterFirstLine.start.offset == ("a" + newline).utf8.count)
        #expect(region(startLine: 2, startColumn: .max, endLine: .max, endColumn: .max)
            .toSourceRange(locationConverter: file.locationConverter) == nil)
    }

    @Test
    func excludesRegionsEntirelyBeforeOrAfterTheFile() {
        let file = SwiftLintFile(contents: "a")
        #expect(region(startLine: 0, startColumn: nil, endLine: 0, endColumn: .max)
            .toSourceRange(locationConverter: file.locationConverter) == nil)
        #expect(region(startLine: 2, startColumn: nil, endLine: .max, endColumn: .max)
            .toSourceRange(locationConverter: file.locationConverter) == nil)
        #expect(region(startLine: 1, startColumn: nil, endLine: 1, endColumn: nil)
            .toSourceRange(locationConverter: file.locationConverter) == nil)
    }

    @Test
    func returnsNilWhenALineIsMissing() {
        let file = SwiftLintFile(contents: "a")
        let value = Region(start: Location(file: nil, line: nil), end: Location(file: nil, line: 1),
                           disabledRuleIdentifiers: [])
        #expect(value.toSourceRange(locationConverter: file.locationConverter) == nil)
    }
}
