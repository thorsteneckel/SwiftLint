import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct ImmediatelyCaughtEnumErrorRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "immediately_caught_enum_error",
        name: "Immediately Caught Enum Error",
        description: "Use direct control flow instead of throwing an enum case solely to enter the local catch",
        rationale: """
            A bare catch can sometimes be reached only by an explicit throw in its own do block.
            When the error is a plain enum case and the handler ignores it, a direct branch can express the same work.
            The analyzer checks the enum declaration, the single path that throws, and the proposed control flow.
            Shared error handling, filtered catches, rethrows and error translation retain their distinct behavior.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            enum Fault: Error { case missing }
            func f(_ flag: Bool, _ work: () throws -> Void) {
                do { if flag { throw Fault.missing }; try work() } catch { print("failed") }
            }
            """,
            """
            enum Fault: Error { case missing }
            func f(_ flag: Bool) {
                do { if flag { throw Fault.missing } } catch { print(error) }
            }
            """,
            """
            enum Fault: Error { case missing }
            func f(_ flag: Bool) throws {
                do { if flag { throw Fault.missing } } catch Fault.missing { print("failed") }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            enum Fault: Error { case missing }
            func f() {
                do { ↓throw Fault.missing } catch { print("error") }
            }
            """,
            """
            enum Fault: Error { case missing }
            func f(_ flag: Bool) { do { if flag { ↓throw Fault.missing } } catch { print("failed") } }
            """,
            """
            enum Fault: Error { case missing }
            func f(_ flag: Bool) -> Int {
                do { guard flag else { ↓throw Fault.missing } } catch { return 0 }
                return 1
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
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.sites.isNotEmpty, visitor.cases.isNotEmpty,
              path.passesSourceKitTypeChecking(compilerArguments: compilerArguments) else { return [] }
        return visitor.sites.compactMap { site in
            guard site.referencesPlainCase(visitor.cases, path: path, arguments: compilerArguments),
                  site.directBranchTypeChecks(source: file.contents, path: path, arguments: compilerArguments)
            else { return nil }
            let position = site.thrown.throwKeyword.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var sites = [Site]()
        var cases = [Int: Int]()

        override func visitPost(_ node: EnumDeclSyntax) {
            guard node.attributes.isEmpty, node.genericParameterClause == nil else { return }
            var offsets = [Int]()
            for member in node.memberBlock.members {
                guard let group = member.decl.as(EnumCaseDeclSyntax.self), group.attributes.isEmpty,
                      group.elements.allSatisfy({ $0.parameterClause == nil }) else { return }
                offsets.append(contentsOf: group.elements.map(\.name.positionAfterSkippingLeadingTrivia.utf8Offset))
            }
            for offset in offsets {
                cases[offset] = node.name.positionAfterSkippingLeadingTrivia.utf8Offset
            }
        }

        override func visitPost(_ node: DoStmtSyntax) {
            if let site = Site(node) {
                sites.append(site)
            }
        }
    }
}

private struct Site {
    let node: DoStmtSyntax
    let thrown: ThrowStmtSyntax
    let typeName: TokenSyntax
    let caseName: TokenSyntax
    let handler: CodeBlockSyntax
    let condition: ExprSyntax?
    let negated: Bool

    init?(_ node: DoStmtSyntax) {
        guard !node.hasError, node.parent?.is(CodeBlockItemSyntax.self) == true, node.throwsClause == nil,
              let clause = node.catchClauses.onlyElement, clause.catchItems.isEmpty, clause.body.statements.isNotEmpty,
              !clause.body.tokens(viewMode: .sourceAccurate).contains(where: {
                  [.identifier("error"), .identifier("`error`"), .keyword(.throw), .keyword(.try), .pound, .poundIf]
                      .contains($0.tokenKind)
              }), let item = node.body.statements.onlyElement?.item else { return nil }
        if let unconditional = item.as(ThrowStmtSyntax.self) {
            thrown = unconditional
            condition = nil
            negated = false
        } else if let branch = item.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self),
                  branch.elseBody == nil, let test = branch.conditions.directCondition,
                  let failure = branch.body.statements.onlyElement?.item.as(ThrowStmtSyntax.self) {
            thrown = failure
            condition = test
            negated = false
        } else if let branch = item.as(GuardStmtSyntax.self), let test = branch.conditions.directCondition,
                  let failure = branch.body.statements.onlyElement?.item.as(ThrowStmtSyntax.self) {
            thrown = failure
            condition = test
            negated = true
        } else {
            return nil
        }
        guard let member = thrown.expression.as(MemberAccessExprSyntax.self),
              let type = member.base?.as(DeclReferenceExprSyntax.self)?.baseName else { return nil }
        self.node = node
        handler = clause.body
        typeName = type
        caseName = member.declName.baseName
    }

    func referencesPlainCase(_ cases: [Int: Int], path: URL, arguments: [String]) -> Bool {
        guard let type = path.declarationOffset(at: typeName, kind: "enum", arguments: arguments),
              let element = path.declarationOffset(at: caseName, kind: "enumelement", arguments: arguments)
        else { return false }
        return cases[element] == type
    }

    func directBranchTypeChecks(source: String, path: URL, arguments: [String]) -> Bool {
        let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = node.endPositionBeforeTrailingTrivia.utf8Offset
        let bytes = source.utf8
        guard let lower = bytes.index(bytes.startIndex, offsetBy: start, limitedBy: bytes.endIndex),
              let upper = bytes.index(bytes.startIndex, offsetBy: end, limitedBy: bytes.endIndex)
        else { return false }
        let prefix: String
        if let condition {
            prefix = negated ? "if !(\(condition.trimmedDescription)) " : "if \(condition.trimmedDescription) "
        } else {
            prefix = "do "
        }
        var contents = source
        contents.replaceSubrange(lower..<upper, with: prefix + handler.trimmedDescription)
        return path.withTypeCheckedBuffer(contents: contents, compilerArguments: arguments) { virtual, inputs in
            guard negated else { return true }
            let operatorOffset = ByteCount(start + "if ".utf8.count)
            let cursor = Request.cursorInfoWithoutSymbolGraph(file: virtual.filepath, offset: operatorOffset,
                                                              arguments: inputs)
            guard let symbol = try? cursor.sendIfNotDisabled() else { return false }
            return symbol["key.is_system"]?.isEqualTo(true) == true &&
                symbol["key.modulename"]?.isEqualTo("Swift") == true && symbol["key.name"]?.isEqualTo("!(_:)") == true
        }
    }
}

private extension ConditionElementListSyntax {
    var directCondition: ExprSyntax? {
        guard let expression = onlyElement?.condition.as(ExprSyntax.self),
              !expression.tokens(viewMode: .sourceAccurate).contains(where: {
                  [.keyword(.try), .keyword(.throw), .keyword(.await), .pound, .poundIf].contains($0.tokenKind)
              }) else { return nil }
        return expression
    }
}

private extension URL {
    func declarationOffset(at token: TokenSyntax, kind: String, arguments: [String]) -> Int? {
        let offset = ByteCount(token.positionAfterSkippingLeadingTrivia.utf8Offset)
        let request = Request.cursorInfoWithoutSymbolGraph(file: filepath, offset: offset, arguments: arguments)
        guard let info = try? request.sendIfNotDisabled(),
              info["key.kind"]?.isEqualTo("source.lang.swift.ref." + kind) == true,
              let source = info["key.filepath"] as? String, let position = info["key.offset"] as? Int64,
              source == filepath || URL(fileURLWithPath: source).resolvingSymlinksInPath() == resolvingSymlinksInPath()
        else { return nil }
        return Int(position)
    }
}
