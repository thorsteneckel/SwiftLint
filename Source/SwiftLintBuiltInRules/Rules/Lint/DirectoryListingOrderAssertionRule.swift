import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct DirectoryListingOrderAssertionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "directory_listing_order_assertion",
        name: "Directory Listing Order Assertion",
        description: "Compare directory entries independently of FileManager's undefined listing order",
        rationale: """
            FileManager does not guarantee the order of the names returned by contentsOfDirectory(atPath:).
            An equality assertion against multiple distinct names can depend on the filesystem's enumeration order.
            Compare sets when only membership matters, or sort both sides by the same documented key.
            This analyzer checks Swift Testing and XCTest assertions, including immutable local aliases.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            import Testing
            func check(_ path: String) throws {
                let names = try FileManager.default.contentsOfDirectory(atPath: path)
                #expect(names.sorted() == ["README", "Sources"])
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            import Testing
            func check(_ path: String) throws {
                let names = try FileManager.default.contentsOfDirectory(atPath: path)
                #↓expect(names == ["README", "Sources"])
            }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.hasListing, visitor.assertions.isNotEmpty else { return [] }
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.assertions.compactMap { assertion in
            guard assertion.dependsOnListingOrder(symbols: symbols, constants: visitor.constants, types: types)
            else { return nil }
            let position = assertion.name.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var assertions = [ListingAssertion]()
        var hasListing = false

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let name = node.calledExpression.lastToken(viewMode: .sourceAccurate) else { return }
            if name.text == "contentsOfDirectory", node.arguments.onlyElement?.label?.text == "atPath" {
                hasListing = true
            } else if name.text == "XCTAssertEqual", node.arguments.count >= 2,
                      let first = node.arguments.first, let second = node.arguments.dropFirst().first,
                      first.label == nil, second.label == nil {
                assertions.append(ListingAssertion(name: name, equality: nil, lhs: first.expression,
                                                   rhs: second.expression))
            }
        }

        override func visitPost(_ node: MacroExpansionExprSyntax) {
            guard ["expect", "require"].contains(node.macroName.text), let first = node.arguments.first,
                  first.label == nil, let comparison = first.expression.unwrappedListingOperand
                    .as(InfixOperatorExprSyntax.self),
                  let equality = comparison.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  equality.text == "==" else { return }
            assertions.append(ListingAssertion(name: node.macroName, equality: equality,
                                               lhs: comparison.leftOperand, rhs: comparison.rightOperand))
        }
    }
}

private struct ListingAssertion {
    let name: TokenSyntax
    let equality: TokenSyntax?
    let lhs: ExprSyntax
    let rhs: ExprSyntax

    func dependsOnListingOrder(
        symbols: FoundationFileSymbols, constants: FileLocalConstants, types: SourceKitExpressionTypes
    ) -> Bool {
        guard types[lhs] == "Swift.Array<Swift.String>", types[rhs] == "Swift.Array<Swift.String>",
              let left = lhs.listingValue(constants, symbols: symbols),
              let right = rhs.listingValue(constants, symbols: symbols) else { return false }
        let source: ExprSyntax
        if left.isDistinctFileNameList {
            source = right
        } else if right.isDistinctFileNameList {
            source = left
        } else {
            return false
        }
        guard let call = source.as(FunctionCallExprSyntax.self), let arg = call.arguments.onlyElement,
              arg.label?.text == "atPath", let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              let manager = member.base, symbols.isKnownManager(manager, constants: constants),
              symbols.isFoundation(member.declName.baseName, owner: .manager, matching: {
                  $0 == "contentsOfDirectory(atPath:)"
              }) else { return false }
        if let equality {
            return equality.refersToStandardLibrarySymbol(named: "==(_:_:)", in: symbols.path,
                                                          compilerArguments: symbols.arguments) &&
                name.refersToSystemSymbol(named: name.text + "(_:_:sourceLocation:)", inModules: ["Testing"],
                                          in: symbols.path, compilerArguments: symbols.arguments)
        }
        return name.refersToSystemSymbol(named: "XCTAssertEqual(_:_:_:file:line:)", inModules: ["XCTest"],
                                         in: symbols.path, compilerArguments: symbols.arguments)
    }
}

private extension ExprSyntax {
    var unwrappedListingOperand: ExprSyntax {
        if let tried = `as`(TryExprSyntax.self), tried.questionOrExclamationMark?.text != "?" {
            return tried.expression.unwrappedListingOperand
        }
        if let group = `as`(TupleExprSyntax.self)?.elements.onlyElement, group.label == nil {
            return group.expression.unwrappedListingOperand
        }
        return self
    }

    func listingValue(_ constants: FileLocalConstants, symbols: FoundationFileSymbols) -> ExprSyntax? {
        var seen = Set<Int>()
        var value = unwrappedListingOperand
        while value.is(DeclReferenceExprSyntax.self) {
            guard let resolved = constants.value(of: value, in: symbols.path, arguments: symbols.arguments,
                                                 visited: &seen) else { return nil }
            value = resolved.unwrappedListingOperand
        }
        return value
    }

    var isDistinctFileNameList: Bool {
        guard let names = `as`(ArrayExprSyntax.self)?.elements, names.count >= 2 else { return false }
        let values = names.compactMap { $0.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue }
        return Set(values).count == names.count
    }
}
