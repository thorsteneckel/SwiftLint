import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct BusinessBitwiseOperationRule: AnalyzerRule {
    var configuration = BusinessBitwiseOperationConfiguration()

    private static let exampleConfig = ["business_functions": ["main.discount(_:)"]]

    static let description = RuleDescription(
        identifier: "business_bitwise_operation",
        name: "Business Bitwise Operation",
        description: "Consider a named domain operation for this bitwise calculation in business logic",
        rationale: """
            List the module-qualified functions that express high-level business policy in `business_functions`.
            You can also use an exact compiler USR to select one overload. Leave binary protocols, system
            adapters and implementations of named bit operations outside that list.

            The analyzer checks standard integer operators on literals, integer parameters and immutable
            aliases of those values. OptionSet implementations, custom operators, raw-value access and
            expressions passed to other APIs are exempt. A finding asks for review because a bit operation can
            express a legitimate domain rule.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: [
            "func encode(_ flags: UInt8) -> UInt8 { flags & 7 }".asExample(configuration: exampleConfig),
        ],
        triggeringExamples: [
            "func discount(_ code: UInt8) -> UInt8 { code ↓& 7 }".asExample(configuration: exampleConfig),
        ],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let functions = configuration.businessFunctions
        guard functions.isNotEmpty, let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.operations.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        var scopes = [AbsolutePosition: Bool]()
        return visitor.operations.compactMap { operation in
            guard let function = operation.function else { return nil }
            let name = function.name.positionAfterSkippingLeadingTrivia
            if scopes[name] == nil {
                let owner = ResolvedSymbolPath(at: function.name, in: path, compilerArguments: compilerArguments)
                scopes[name] = owner.map {
                    functions.contains($0.components.joined(separator: ".")) || functions.contains($0.preciseIdentifier)
                } == true && Self.isBusinessScope(function, file: file, path: path, arguments: compilerArguments)
            }
            guard scopes[name] == true, operation.operands.allSatisfy({ operand in
                guard let type = types[operand], Self.integerTypes.contains(type) else { return false }
                return Self.isBusinessOperand(operand, of: function, constants: visitor.constants,
                                              path: path, arguments: compilerArguments)
            }), operation.token.refersToStandardLibrarySymbol(
                named: operation.name, in: path, compilerArguments: compilerArguments
            ) else { return nil }
            let location = Location(file: file, position: operation.token.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private static let integerTypes: Set<String> = [
        "Swift.Int",
        "Swift.Int8",
        "Swift.Int16",
        "Swift.Int32",
        "Swift.Int64",
        "Swift.Int128",
        "Swift.UInt",
        "Swift.UInt8",
        "Swift.UInt16",
        "Swift.UInt32",
        "Swift.UInt64",
        "Swift.UInt128",
    ]

    private static func isBusinessOperand(
        _ expression: ExprSyntax,
        of function: FunctionDeclSyntax,
        constants: FileLocalConstants,
        path: URL,
        arguments: [String]
    ) -> Bool {
        let parameters = function.signature.parameterClause.parameters.map {
            ($0.secondName ?? $0.firstName).positionAfterSkippingLeadingTrivia.utf8Offset
        }
        var root = expression
        var visited = Set<Int>()
        while let token = root.as(DeclReferenceExprSyntax.self)?.baseName {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
            )
            guard let info = try? request.sendIfNotDisabled(),
                  path.matchesSourceKitFilePath(info["key.filepath"] as? String),
                  let offset = info["key.offset"] as? Int64, visited.insert(Int(offset)).inserted else { return false }
            if parameters.contains(Int(offset)) {
                return true
            }
            guard let alias = constants.initializer(for: token, in: path, arguments: arguments) else { return false }
            root = alias.expression
        }
        return root.is(IntegerLiteralExprSyntax.self)
    }

    private static func isBusinessScope(
        _ function: FunctionDeclSyntax, file: SwiftLintFile, path: URL, arguments: [String]
    ) -> Bool {
        let scope = function.parent?.parent?.parent
        if scope?.is(SourceFileSyntax.self) == true {
            return true
        }
        guard let block = scope?.as(MemberBlockSyntax.self), let nominal = block.parent,
              nominal.as(StructDeclSyntax.self).map({ $0.genericParameterClause == nil }) == true ||
                nominal.as(ClassDeclSyntax.self).map({ $0.genericParameterClause == nil }) == true ||
                nominal.as(EnumDeclSyntax.self).map({ $0.genericParameterClause == nil }) == true ||
                nominal.as(ActorDeclSyntax.self).map({ $0.genericParameterClause == nil }) == true else { return false }

        // Let overload resolution account for conformances introduced in another file or by an inherited protocol.
        let name = "_swiftlintBits" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let prefix = "\nprivate func \(name)Owner() { let _ = "
        let probe = name + "(Self.self)"
        let offset = block.leftBrace.endPositionBeforeTrailingTrivia.utf8Offset
        let start = offset + prefix.utf8.count
        var bytes = Array(file.contents.utf8)
        bytes.insert(contentsOf: (prefix + probe + " }\n").utf8, at: offset)
        let overloads = """

            private func \(name)<T>(_: T.Type) -> Swift.Bool { false }
            private func \(name)<T: Swift.OptionSet>(_: T.Type) -> Swift.Int { 0 }
            """
        guard var source = String(bytes: bytes, encoding: .utf8) else { return false }
        source += "\n" + overloads
        return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
            SourceKitExpressionTypes(file: virtual, compilerArguments: inputs)[start..<start + probe.utf8.count] ==
                "Swift.Bool"
        }
    }
}

private extension BusinessBitwiseOperationRule {
    struct Operation {
        let token: TokenSyntax
        let operands: [ExprSyntax]

        var name: String { token.text + (operands.count == 1 ? "(_:)" : "(_:_:)") }

        var function: FunctionDeclSyntax? {
            var ancestor = token.parent
            while let node = ancestor {
                if let function = node.as(FunctionDeclSyntax.self) {
                    return function
                }
                if node.is(ClosureExprSyntax.self) || node.is(MemberBlockSyntax.self) ||
                    node.is(FunctionCallExprSyntax.self) || node.is(SubscriptCallExprSyntax.self) {
                    return nil
                }
                if let assignment = node.as(InfixOperatorExprSyntax.self),
                   assignment.operator.is(AssignmentExprSyntax.self),
                   assignment.leftOperand.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "rawValue" {
                    return nil
                }
                ancestor = node.parent
            }
            return nil
        }
    }

    final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var operations = [Operation]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: PrefixOperatorExprSyntax) {
            if node.operator.text == "~" {
                operations.append(Operation(token: node.operator, operands: [node.expression]))
            }
        }

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            guard let token = node.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["&", "|", "^", "<<", ">>", "&<<", "&>>", "&=", "|=", "^=", "<<=", ">>=", "&<<=", "&>>="]
                    .contains(token.text) else { return }
            operations.append(Operation(token: token, operands: [node.leftOperand, node.rightOperand]))
        }
    }
}
