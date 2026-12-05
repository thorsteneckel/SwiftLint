import Foundation
import SwiftLintCore
import SwiftSyntax

struct DebugOnlyDecodingInvariantRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "debug_only_decoding_invariant",
        name: "Debug-Only Decoding Invariant",
        description: "Enforce the raw-value initializer's constraint when decoding and throw for a rejected value",
        rationale: """
            An optimized build skips assert. If a failable raw-value initializer rejects values past a bound but
            the Decodable initializer merely asserts that same bound before storing a decoded Int, an archive can
            construct a value the public initializer rejects. Use the validating initializer and throw a decoding
            error when it returns nil. The analyzer checks both comparisons and the standard decoding operations.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            public struct Count: RawRepresentable, Decodable {
                public let rawValue: Int
                public init?(rawValue: Int) {
                    guard rawValue >= 0 else { return nil }
                    self.rawValue = rawValue
                }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            public struct Count: RawRepresentable, Decodable {
                public let rawValue: Int
                public init?(rawValue: Int) {
                    guard rawValue >= 0 else { return nil }
                    self.rawValue = rawValue
                }
                public init(from decoder: any Decoder) throws {
                    let value = try decoder.singleValueContainer().decode(Int.self)
                    ↓assert(value >= 0)
                    self.rawValue = value
                }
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
        guard visitor.sites.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        return visitor.sites.compactMap { site in
            guard site.symbols.allSatisfy({ token, name in
                token.refersToStandardLibrarySymbol(named: name, in: path, compilerArguments: compilerArguments)
            }) else { return nil }
            let location = Location(file: file, position: site.assertion.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var sites = [DecodingInvariant]()

        override func visitPost(_ node: StructDeclSyntax) {
            if let site = DecodingInvariant(node) {
                sites.append(site)
            }
        }
    }
}

private struct DecodingInvariant {
    let assertion: TokenSyntax
    let symbols: [(TokenSyntax, String)]

    init?(_ type: StructDeclSyntax) {
        guard type.parent?.parent?.parent?.is(SourceFileSyntax.self) == true, type.attributes.isEmpty,
              type.modifiers.contains(keyword: .public), type.genericParameterClause == nil,
              let inherited = type.inheritanceClause?.inheritedTypes else { return nil }
        let protocols = inherited.compactMap { $0.type.lastToken(viewMode: .sourceAccurate) }
        guard let raw = protocols.first(where: { $0.text == "RawRepresentable" }),
              let decodable = protocols.first(where: { ["Decodable", "Codable"].contains($0.text) }) else { return nil }
        let members = type.memberBlock.members
        let stored = members.compactMap { $0.decl.as(VariableDeclSyntax.self) }.contains { variable in
            guard variable.attributes.isEmpty, variable.bindingSpecifier.text == "let",
                  let binding = variable.bindings.onlyElement, binding.initializer == nil, binding.accessorBlock == nil
            else { return false }
            return binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "rawValue"
        }
        let initializers = members.compactMap { $0.decl.as(InitializerDeclSyntax.self) }
        guard stored, let rawCheck = initializers.compactMap(RawValueCheck.init).onlyElement,
              let decoded = initializers.compactMap(DecodedValueCheck.init).onlyElement,
              rawCheck.bound.matches(decoded.bound) else { return nil }
        assertion = decoded.assertion
        symbols = [
            (raw, raw.text),
            (decodable, decodable.text),
            (rawCheck.int, "Int"),
            (rawCheck.bound.operation, rawCheck.bound.operatorName),
            (decoded.bound.operation, decoded.bound.operatorName),
        ] + decoded.symbols
    }
}

private struct IntegerBound {
    let operation: TokenSyntax
    let limit: Int
    var operatorName: String { operation.text + "(_:_:)" }

    init?(_ condition: InfixOperatorExprSyntax, checking name: String) {
        guard condition.leftOperand.as(DeclReferenceExprSyntax.self)?.baseName.text == name,
              let operation = condition.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              [">=", ">", "<=", "<"].contains(operation.text),
              let literal = condition.rightOperand.as(IntegerLiteralExprSyntax.self)?.literal.text,
              let limit = Int(literal.replacingOccurrences(of: "_", with: "")), limit < Int.max else { return nil }
        self.limit = limit
        self.operation = operation
    }

    func matches(_ other: Self) -> Bool { limit == other.limit && operation.text == other.operation.text }
}

private struct RawValueCheck {
    let bound: IntegerBound
    let int: TokenSyntax

    init?(_ initDecl: InitializerDeclSyntax) {
        guard initDecl.optionalMark?.text == "?", initDecl.attributes.isEmpty,
              initDecl.signature.effectSpecifiers == nil,
              let param = initDecl.signature.parameterClause.parameters.onlyElement, param.firstName.text == "rawValue",
              param.attributes.isEmpty, let int = param.type.lastToken(viewMode: .sourceAccurate), int.text == "Int",
              let items = initDecl.body?.statements, items.count == 2,
              let check = items.first?.item.as(GuardStmtSyntax.self),
              let condition = check.conditions.onlyElement?.condition.as(InfixOperatorExprSyntax.self),
              let result = check.body.statements.onlyElement?.item.as(ReturnStmtSyntax.self),
              result.expression?.is(NilLiteralExprSyntax.self) == true
        else { return nil }
        let name = (param.secondName ?? param.firstName).text
        guard let bound = IntegerBound(condition, checking: name), items.last?.storesRawValue(named: name) == true
        else { return nil }
        self.bound = bound
        self.int = int
    }
}

private struct DecodedValueCheck {
    let assertion: TokenSyntax
    let bound: IntegerBound
    let symbols: [(TokenSyntax, String)]

    init?(_ initDecl: InitializerDeclSyntax) {
        guard initDecl.optionalMark == nil, initDecl.attributes.isEmpty,
              initDecl.signature.effectSpecifiers?.throwsClause != nil,
              let param = initDecl.signature.parameterClause.parameters.onlyElement, param.firstName.text == "from",
              param.attributes.isEmpty, let decoder = param.type.lastToken(viewMode: .sourceAccurate),
              decoder.text == "Decoder",
              let body = initDecl.body, body.statements.count == 3 else { return nil }
        let items = Array(body.statements)
        guard let local = items[0].item.as(VariableDeclSyntax.self), local.bindingSpecifier.text == "let",
              local.attributes.isEmpty, let binding = local.bindings.onlyElement,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
              let input = binding.initializer?.value.as(TryExprSyntax.self), input.questionOrExclamationMark == nil,
              let decode = input.expression.as(FunctionCallExprSyntax.self),
              let method = decode.calledExpression.as(MemberAccessExprSyntax.self),
              let argument = decode.arguments.onlyElement?.expression.as(MemberAccessExprSyntax.self),
              argument.declName.baseName.text == "self", let int = argument.base?.lastToken(viewMode: .sourceAccurate),
              let container = method.base?.as(FunctionCallExprSyntax.self), container.arguments.isEmpty,
              let single = container.calledExpression.as(MemberAccessExprSyntax.self),
              let receiver = single.base?.as(DeclReferenceExprSyntax.self)?.baseName.text,
              receiver == (param.secondName ?? param.firstName).text,
              let assertion = items[1].item.as(FunctionCallExprSyntax.self), let target = assertion.assertFunction,
              let compare = assertion.arguments.first?.expression.as(InfixOperatorExprSyntax.self),
              let bound = IntegerBound(compare, checking: name), items[2].storesRawValue(named: name)
        else { return nil }
        self.assertion = target
        self.bound = bound
        symbols = [
            (decoder, "Decoder"),
            (int, "Int"),
            (single.declName.baseName, "singleValueContainer()"),
            (method.declName.baseName, "decode(_:)"),
            (target, "assert(_:_:file:line:)"),
        ]
    }
}

private extension CodeBlockItemSyntax {
    func storesRawValue(named name: String) -> Bool {
        guard let write = item.as(InfixOperatorExprSyntax.self), write.operator.is(AssignmentExprSyntax.self),
              let field = write.leftOperand.as(MemberAccessExprSyntax.self), field.declName.baseName.text == "rawValue",
              field.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" else { return false }
        return write.rightOperand.as(DeclReferenceExprSyntax.self)?.baseName.text == name
    }
}

private extension FunctionCallExprSyntax {
    var assertFunction: TokenSyntax? {
        if let name = calledExpression.as(DeclReferenceExprSyntax.self)?.baseName, name.text == "assert" {
            return name
        }
        guard let member = calledExpression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "assert",
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Swift" else { return nil }
        return member.declName.baseName
    }
}
