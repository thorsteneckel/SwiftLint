import Foundation
import SwiftLintCore
import SwiftSyntax

struct RegularFileEmptinessReadRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "regular_file_emptiness_read",
        name: "Regular File Emptiness Read",
        description: "Consider the file-size resource value when you only need the reported size of a regular file",
        rationale: """
            Reading an entire file to see whether it is empty allocates memory proportional to its contents.
            When its reported length is sufficient, fetch fileSizeKey with isRegularFileKey and test the fileSize value.
            Handle unavailable metadata explicitly. A size query does not validate read permissions or detect
            content supplied dynamically by a virtual filesystem, and a cached resource value can be stale.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func empty(_ url: URL) throws -> Bool { try Data(contentsOf: url).isEmpty }
            """,
            """
            import Foundation
            func empty(_ url: URL) throws -> Bool {
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                return info.isRegularFile == true && info.fileSize == 0
            }
            """,
            """
            import Foundation
            func empty(_ url: URL, other: URL) throws -> Bool {
                let info = try url.resourceValues(forKeys: [.isRegularFileKey])
                guard info.isRegularFile == true else { return false }
                return try Data(contentsOf: other).isEmpty
            }
            """,
            """
            import Foundation
            extension Data { init(contentsOf url: URL) throws { self.init() } }
            func empty(_ url: URL) throws -> Bool {
                guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { return false }
                return try Data(contentsOf: url).isEmpty
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func empty(_ url: URL) throws -> Bool {
                guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { return false }
                return try ↓Data(contentsOf: url).isEmpty
            }
            """,
            """
            import Foundation
            func empty(_ url: URL) throws -> Bool {
                let info = try url.resourceValues(forKeys: [.isRegularFileKey])
                if info.isRegularFile == true {
                    let bytes = try ↓Data(contentsOf: url)
                    return bytes.count == 0
                }
                return false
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
            guard site.references.allSatisfy({ $0.matches(in: path, arguments: compilerArguments) })
            else { return nil }
            let location = Location(file: file, position: site.position)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var sites = [Site]()

        override func visitPost(_ node: FunctionDeclSyntax) {
            if let site = Site(node) {
                sites.append(site)
            }
        }
    }
}

private struct Reference {
    let token: TokenSyntax
    let name: String
    let modules: Set<String>

    init(_ token: TokenSyntax, _ name: String, modules: Set<String> = ["Foundation", "FoundationEssentials"]) {
        self.token = token
        self.name = name
        self.modules = modules
    }

    func matches(in file: URL, arguments: [String]) -> Bool {
        token.refersToSystemSymbol(named: name, inModules: modules, in: file, compilerArguments: arguments)
    }
}

private struct Site {
    let position: AbsolutePosition
    let references: [Reference]

    init?(_ function: FunctionDeclSyntax) {
        guard let body = function.body else { return nil }
        var items = Array(body.statements)[...]
        let metadata = items.first?.immutableValue
        if metadata != nil {
            items = items.dropFirst()
        }
        guard let statement = items.first else { return nil }
        let conditions: ConditionElementListSyntax
        if let check = statement.item.as(GuardStmtSyntax.self) {
            conditions = check.conditions
            items = items.dropFirst()
        } else if let branch = statement.item.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self) ??
            statement.item.as(IfExprSyntax.self) {
            conditions = branch.conditions
            items = Array(branch.body.statements)[...]
        } else {
            return nil
        }
        guard let guardInfo = FileCheck(conditions, metadata: metadata),
              function.signature.parameterClause.parameters.contains(where: {
                  ($0.secondName ?? $0.firstName).text == guardInfo.path
              }),
              let read = EmptinessRead(items, path: guardInfo.path) else { return nil }
        position = read.type.positionAfterSkippingLeadingTrivia
        references = guardInfo.references + read.references
    }
}

private struct FileCheck {
    let path: String
    let references: [Reference]

    init?(_ conditions: ConditionElementListSyntax, metadata: (String, ExprSyntax)?) {
        guard let condition = conditions.onlyElement?.condition.as(ExprSyntax.self),
              let test = (condition.plainTry ?? condition).as(InfixOperatorExprSyntax.self),
              let equality = test.operator.as(BinaryOperatorExprSyntax.self)?.operator, equality.text == "==",
              test.rightOperand.as(BooleanLiteralExprSyntax.self)?.literal.text == "true",
              let property = test.leftOperand.as(MemberAccessExprSyntax.self),
              property.declName.baseName.text == "isRegularFile",
              let base = property.base else { return nil }
        let query: ExprSyntax
        if let (name, value) = metadata {
            guard base.localName == name, let call = value.plainTry else { return nil }
            query = call
        } else {
            guard condition.plainTry != nil else { return nil }
            query = base
        }
        guard let call = query.as(FunctionCallExprSyntax.self),
              let method = call.calledExpression.as(MemberAccessExprSyntax.self),
              let url = method.base?.localName, method.declName.baseName.text == "resourceValues",
              let argument = call.arguments.onlyElement, argument.label?.text == "forKeys",
              let keys = argument.expression.as(ArrayExprSyntax.self)?.elements,
              let key = keys.compactMap(\.expression.finalName).first(where: { $0.text == "isRegularFileKey" })
        else { return nil }
        path = url
        references = [
            Reference(equality, "==(_:_:)", modules: ["Swift"]),
            Reference(property.declName.baseName, "isRegularFile"),
            Reference(method.declName.baseName, "resourceValues(forKeys:)"),
            Reference(key, "isRegularFileKey", modules: ["Foundation", "Foundation.NSURL", "FoundationEssentials"]),
        ]
    }
}

private struct EmptinessRead {
    let type: TokenSyntax
    let references: [Reference]

    init?(_ items: ArraySlice<CodeBlockItemSyntax>, path: String) {
        guard let returned = items.last?.item.as(ReturnStmtSyntax.self)?.expression else { return nil }
        let expression = returned.plainTry ?? returned
        let member: MemberAccessExprSyntax
        var checks = [Reference]()
        if let test = expression.as(InfixOperatorExprSyntax.self) {
            guard let comparison = test.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["==", "!="].contains(comparison.text),
                  test.rightOperand.as(IntegerLiteralExprSyntax.self)?.literal.text == "0",
                  let count = test.leftOperand.as(MemberAccessExprSyntax.self), count.declName.baseName.text == "count"
            else { return nil }
            member = count
            checks.append(Reference(comparison, comparison.text + "(_:_:)", modules: ["Swift"]))
        } else {
            guard let empty = expression.as(MemberAccessExprSyntax.self), empty.declName.baseName.text == "isEmpty"
            else { return nil }
            member = empty
        }
        guard let base = member.base else { return nil }
        let read: ExprSyntax
        if items.count == 2, let (name, initializer) = items.first?.immutableValue {
            guard base.localName == name, let operation = initializer.plainTry else { return nil }
            read = operation
        } else {
            guard items.count == 1, returned.plainTry != nil else { return nil }
            read = base
        }
        guard let call = read.as(FunctionCallExprSyntax.self), let type = call.calledExpression.finalName,
              type.text == "Data", let argument = call.arguments.onlyElement, let label = argument.label,
              label.text == "contentsOf", argument.expression.localName == path else { return nil }
        self.type = type
        let property = member.declName.baseName
        references = checks + [
            Reference(type, "Data"),
            Reference(label, "init(contentsOf:options:)"),
            Reference(property, property.text, modules: ["Swift", "Foundation", "FoundationEssentials"]),
        ]
    }
}

private extension CodeBlockItemSyntax {
    var immutableValue: (String, ExprSyntax)? {
        guard let declaration = item.as(VariableDeclSyntax.self), declaration.bindingSpecifier.text == "let",
              declaration.attributes.isEmpty, let binding = declaration.bindings.onlyElement,
              binding.accessorBlock == nil,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
              let value = binding.initializer?.value else { return nil }
        return (name, value)
    }
}

private extension ExprSyntax {
    var plainTry: ExprSyntax? {
        guard let operation = `as`(TryExprSyntax.self), operation.questionOrExclamationMark == nil else { return nil }
        return operation.expression
    }

    var localName: String? { `as`(DeclReferenceExprSyntax.self)?.baseName.text }

    var finalName: TokenSyntax? {
        `as`(DeclReferenceExprSyntax.self)?.baseName ?? `as`(MemberAccessExprSyntax.self)?.declName.baseName
    }
}
