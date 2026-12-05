import Foundation
import SwiftLintFramework
import SwiftSyntax
import Testing

@Suite
struct CRLFLocationIntegrationTests {
    private func violations(in contents: String) throws -> [StyleViolation] {
        let configuration = try Configuration(dict: [:], ruleList: RuleList(rules: CRLFDiagnosticRule.self))
        let file = SwiftLintFile(contents: contents)
        let storage = RuleStorage()
        return Linter(file: file, configuration: configuration)
            .collect(into: storage).styleViolations(using: storage)
    }

    @Test
    func reportsPhysicalLocationAfterCRLF() throws {
        let result = try violations(in: "// comment\r\nlet value = 0\r\n")
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 5)
    }

    @Test(arguments: [
        "// swiftlint:disable:next crlf_location_test\r\nlet value = 0\r\n",
        "let value = 0 // swiftlint:disable:this crlf_location_test\r\n",
        "let value = 0\r\n// swiftlint:disable:previous crlf_location_test\r\n",
    ])
    func lineScopedDisableCommandsMatchPhysicalLocations(contents: String) throws {
        #expect(try violations(in: contents).isEmpty)
    }
}

private struct CRLFDiagnosticRule: Rule, SourceKitFreeRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "crlf_location_test",
        name: "CRLF Location Test",
        description: "Test a diagnostic location",
        kind: .lint
    )

    func validate(file: SwiftLintFile) -> [StyleViolation] {
        let contents = file.contents
        guard let range = contents.range(of: "value"),
              let index = range.lowerBound.samePosition(in: contents.utf8) else { return [] }
        let offset = contents.utf8.distance(from: contents.utf8.startIndex, to: index)
        let location = Location(file: file, position: AbsolutePosition(utf8Offset: offset))
        return [StyleViolation(ruleDescription: Self.description, location: location)]
    }
}
