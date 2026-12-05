import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct DynamicFactoryReturnTypeRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "dynamic_factory_return_type",
        name: "Dynamic Factory Return Type",
        description: "Return Self from this class factory so callers can use its dynamic type without a forced cast",
        rationale: """
            A class factory that constructs the receiver's dynamic type can express that relationship in its return
            type. The analyzer checks a file-private class, a nonoverridable factory and forced casts at all its
            uses. It type-checks the factory with a Self result and verifies that removing the casts preserves each
            caller's declared type and selected method. A factory can also explicitly construct its base class.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            private class Document {
                required init() {}
                static func make() -> Self { Self.init() }
            }
            private final class Report: Document {}
            private func report() -> Report { Report.make() }
            """,
        ]),
        triggeringExamples: #examples([
            """
            private class Document {
                required init() {}
                static func make() -> ↓Document { Self.init() }
            }
            private final class Report: Document {}
            private func report() -> Report { Report.make() as! Report }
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
        let finder = Visitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard finder.factories.isNotEmpty, !finder.hasGeneratedUses,
              path.passesSourceKitTypeChecking(compilerArguments: compilerArguments) else { return [] }
        let bytes = Array(file.contents.utf8)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return finder.factories.compactMap { factory in
            guard !finder.conditionalNames.contains(factory.method.text),
                  factory.supportsSelf(uses: finder.uses[factory.method.text, default: []], types: types,
                                       bytes: bytes, path: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: factory.result.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var factories = [DynamicFactory]()
        var uses = [String: [DeclReferenceExprSyntax]]()
        var conditionalNames = Set<String>()
        var hasGeneratedUses = false

        override func visitPost(_ node: ClassDeclSyntax) {
            guard node.parent?.parent?.parent?.is(SourceFileSyntax.self) == true, node.attributes.isEmpty,
                  node.genericParameterClause == nil, node.inheritanceClause == nil,
                  ["private", "fileprivate"].contains(node.modifiers.onlyElement?.name.text) else { return }
            factories += node.memberBlock.members.compactMap {
                $0.decl.as(FunctionDeclSyntax.self).flatMap { DynamicFactory($0, owner: node.name) }
            }
        }

        override func visitPost(_ node: DeclReferenceExprSyntax) {
            uses[node.baseName.text, default: []].append(node)
        }

        override func visitPost(_ node: IfConfigDeclSyntax) {
            conditionalNames.formUnion(node.tokens(viewMode: .sourceAccurate).map(\.text))
        }

        override func visitPost(_: MacroExpansionExprSyntax) { hasGeneratedUses = true }

        override func visitPost(_: MacroExpansionDeclSyntax) { hasGeneratedUses = true }

        override func visitPost(_ node: AttributeSyntax) {
            if node.parent?.parent?.is(AttributedTypeSyntax.self) != true,
               node.parent?.parent?.is(ImportDeclSyntax.self) != true {
                hasGeneratedUses = true
            }
        }
    }
}

private struct DynamicFactory {
    let owner: TokenSyntax
    let result: TokenSyntax
    let method: TokenSyntax
    let constructor: TokenSyntax

    init?(_ function: FunctionDeclSyntax, owner: TokenSyntax) {
        let modifiers = Set(function.modifiers.map(\.name.text))
        guard modifiers.isSubset(of: ["static", "final", "class", "fileprivate", "private"]),
              modifiers.contains("static") || modifiers.isSuperset(of: ["final", "class"]),
              function.attributes.isEmpty, function.genericParameterClause == nil,
              function.signature.effectSpecifiers == nil,
              let type = function.signature.returnClause?.type.as(IdentifierTypeSyntax.self),
              type.genericArgumentClause == nil, type.name.text == owner.text,
              let item = function.body?.statements.onlyElement?.item,
              let expression = item.as(ReturnStmtSyntax.self)?.expression ?? item.as(ExprSyntax.self),
              let call = expression.as(FunctionCallExprSyntax.self),
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "init",
              let receiver = member.base?.as(DeclReferenceExprSyntax.self),
              ["Self", "self"].contains(receiver.baseName.text)
        else { return nil }
        self.owner = owner
        self.result = type.name
        method = function.name
        constructor = member.declName.baseName
    }

    func supportsSelf(
        uses: [DeclReferenceExprSyntax],
        types: SourceKitExpressionTypes,
        bytes: [UInt8],
        path: URL,
        arguments: [String]
    ) -> Bool {
        func original(_ token: TokenSyntax) -> String? {
            path.factoryUSR(at: token.factoryOffset, arguments: arguments)
        }
        guard let declaration = original(method), let construction = original(constructor),
              let base = original(owner), original(result) == base else { return false }
        var casts = [FactoryCast]()
        var other = [(Int, String)]()
        for use in uses {
            guard let symbol = original(use.baseName) else { return false }
            if symbol == declaration {
                guard let cast = FactoryCast(use, types: types), let derived = original(cast.receiver),
                      derived != base, original(cast.target) == derived, original(cast.context) == derived
                else { return false }
                casts.append(cast)
            } else {
                other.append((use.baseName.factoryOffset, symbol))
            }
        }
        guard casts.isNotEmpty else { return false }
        let range = result.factoryRange
        var revised = bytes
        // Blank only the cast suffixes so all original offsets remain usable after the one type edit.
        for cast in casts {
            let suffix = cast.suffix
            revised.replaceSubrange(suffix, with: repeatElement(UInt8(32), count: suffix.count))
        }
        revised.replaceSubrange(range, with: "Self".utf8)
        guard let contents = String(bytes: revised, encoding: .utf8) else { return false }
        func moved(_ offset: Int) -> Int { offset < range.upperBound ? offset : offset + 4 - range.count }
        return path.withTypeCheckedBuffer(contents: contents, compilerArguments: arguments) { virtual, inputs in
            func updated(_ offset: Int) -> String? { virtual.factoryUSR(at: moved(offset), arguments: inputs) }
            guard let revisedMethod = updated(method.factoryOffset), updated(constructor.factoryOffset) == construction,
                  other.allSatisfy({ updated($0.0) == $0.1 }) else { return false }
            return casts.allSatisfy { cast in
                guard let receiver = updated(cast.receiver.factoryOffset) else { return false }
                return updated(cast.method.factoryOffset) == revisedMethod &&
                    updated(cast.context.factoryOffset) == receiver
            }
        }
    }
}

private struct FactoryCast {
    let method: TokenSyntax
    let receiver: TokenSyntax
    let target: TokenSyntax
    let context: TokenSyntax
    let suffix: Range<Int>

    init?(_ reference: DeclReferenceExprSyntax, types: SourceKitExpressionTypes) {
        guard let member = reference.parent?.as(MemberAccessExprSyntax.self),
              let base = member.base?.as(DeclReferenceExprSyntax.self),
              let call = member.parent?.as(FunctionCallExprSyntax.self),
              let cast = call.parent?.as(AsExprSyntax.self),
              cast.questionOrExclamationMark?.tokenKind == .exclamationMark,
              let target = cast.type.as(IdentifierTypeSyntax.self), target.genericArgumentClause == nil,
              base.baseName.text == target.name.text, let type = types[cast], let originalType = types[call],
              type != originalType, let context = cast.factoryContext, context.text == target.name.text
        else { return nil }
        method = reference.baseName
        receiver = base.baseName
        self.target = target.name
        self.context = context
        suffix = cast.asKeyword.factoryOffset..<cast.endPositionBeforeTrailingTrivia.utf8Offset
    }
}

private extension AsExprSyntax {
    /// A concrete return type or local annotation asks the compiler to check the direct call as that subclass.
    var factoryContext: TokenSyntax? {
        if let binding = parent?.as(InitializerClauseSyntax.self)?.parent?.as(PatternBindingSyntax.self) {
            return binding.typeAnnotation?.type.as(IdentifierTypeSyntax.self)?.name
        }
        let item = parent?.as(ReturnStmtSyntax.self)?.parent?.as(CodeBlockItemSyntax.self) ??
            parent?.as(CodeBlockItemSyntax.self)
        guard let function = item?.parent?.parent?.parent?.as(FunctionDeclSyntax.self) else { return nil }
        return function.signature.returnClause?.type.as(IdentifierTypeSyntax.self)?.name
    }
}

private extension TokenSyntax {
    var factoryOffset: Int { positionAfterSkippingLeadingTrivia.utf8Offset }
    var factoryRange: Range<Int> { factoryOffset..<endPositionBeforeTrailingTrivia.utf8Offset }
}

private extension URL {
    func factoryUSR(at offset: Int, arguments: [String]) -> String? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: filepath, offset: ByteCount(offset), arguments: arguments
        )
        return (try? request.sendIfNotDisabled())?["key.usr"] as? String
    }
}
