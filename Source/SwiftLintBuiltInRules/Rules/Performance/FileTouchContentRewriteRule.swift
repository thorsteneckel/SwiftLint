import Foundation
import SwiftLintCore
import SwiftSyntax

struct FileTouchContentRewriteRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_touch_content_rewrite",
        name: "File Touch Content Rewrite",
        description: "Update the modification date directly when touching an existing regular file",
        rationale: """
            Reading all bytes and writing them back consumes memory and can overwrite concurrent edits.
            A touch helper for existing regular files can set FileAttributeKey.modificationDate with FileManager.
            Review permissions, errors and races when switching to a metadata operation. The analyzer looks for
            an explicit regular-file and symbolic-link check and matching Foundation reads and writes at one URL.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func touch(_ url: URL) throws {
                try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
            }
            """,
            """
            import Foundation
            func touch(_ url: URL) throws {
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink == false else { return }
                try Data().write(to: url)
            }
            """,
            """
            import Foundation
            func touch(_ url: URL) throws {
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink == false else { return }
                try Data(contentsOf: url).write(to: url, options: .atomic)
            }
            """,
            """
            import Foundation
            func touch(_ url: URL) throws { try Data(contentsOf: url).write(to: url) }
            """,
            """
            import Foundation
            extension Data { func write(to url: URL) throws {} }
            func touch(_ url: URL) throws {
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink == false else { return }
                try Data(contentsOf: url).write(to: url)
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func touch(_ url: URL) throws {
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink == false else { return }
                try Data(contentsOf: url).↓write(to: url)
            }
            """,
            """
            import Foundation
            func updateModificationDate(of url: URL) throws {
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard info.isSymbolicLink == false, info.isRegularFile == true else { return }
                let contents = try Data(contentsOf: url)
                try contents.↓write(to: url)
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
        let names = ["touch", "touchExistingFile", "updateModificationDate", "updateModificationTime"]
        guard names.contains(function.name.text),
              let parameter = function.signature.parameterClause.parameters.onlyElement,
              let body = function.body else { return nil }
        let path = (parameter.secondName ?? parameter.firstName).text
        let items = Array(body.statements)
        guard (3...4).contains(items.count), let (info, metadata) = items[0].immutableValue,
              let query = metadata.plainTry, let resourceReferences = resourceQuery(query, path: path),
              let conditions = items[1].item.as(GuardStmtSyntax.self),
              let guardReferences = regularFileGuard(conditions, info: info), let last = items.last,
              let write = last.item.as(ExprSyntax.self)?.plainTry?.as(FunctionCallExprSyntax.self),
              let member = write.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "write",
              let receiver = member.base, let argument = write.onlyArgument(named: "to"), argument.localName == path
        else { return nil }
        let read: ExprSyntax
        if items.count == 4 {
            guard let (bytes, initializer) = items[2].immutableValue, receiver.localName == bytes,
                  let expression = initializer.plainTry else { return nil }
            read = expression
        } else {
            read = receiver
        }
        guard let constructor = read.as(FunctionCallExprSyntax.self),
              let type = constructor.calledExpression.finalName, type.text == "Data",
              let source = constructor.arguments.onlyElement, let label = source.label, label.text == "contentsOf",
              constructor.trailingClosure == nil, source.expression.localName == path else { return nil }
        position = member.declName.baseName.positionAfterSkippingLeadingTrivia
        references = resourceReferences + guardReferences + [
            Reference(type, "Data"),
            Reference(label, "init(contentsOf:options:)"),
            Reference(member.declName.baseName, "write(to:options:)"),
        ]
    }
}

private func resourceQuery(_ expr: ExprSyntax, path: String) -> [Reference]? {
    guard let call = expr.as(FunctionCallExprSyntax.self),
          let member = call.calledExpression.as(MemberAccessExprSyntax.self),
          member.base?.localName == path, member.declName.baseName.text == "resourceValues",
          let keys = call.onlyArgument(named: "forKeys")?.as(ArrayExprSyntax.self)?.elements, keys.count == 2
    else { return nil }
    let tokens = keys.compactMap(\.expression.finalName)
    guard Set(tokens.map(\.text)) == ["isRegularFileKey", "isSymbolicLinkKey"] else { return nil }
    return [Reference(member.declName.baseName, "resourceValues(forKeys:)")] + tokens.map {
        Reference($0, $0.text, modules: ["Foundation", "Foundation.NSURL", "FoundationEssentials"])
    }
}

private func regularFileGuard(_ statement: GuardStmtSyntax, info: String) -> [Reference]? {
    guard let exit = statement.body.statements.onlyElement, exit.item.is(ReturnStmtSyntax.self) ||
        exit.item.is(ThrowStmtSyntax.self), statement.conditions.count == 2 else { return nil }
    var tested = Set<String>()
    var references = [Reference]()
    for condition in statement.conditions {
        guard let operation = condition.condition.as(InfixOperatorExprSyntax.self),
              let equality = operation.operator.as(BinaryOperatorExprSyntax.self)?.operator, equality.text == "==",
              let member = operation.leftOperand.as(MemberAccessExprSyntax.self), member.base?.localName == info,
              let literal = operation.rightOperand.as(BooleanLiteralExprSyntax.self)?.literal.text else { return nil }
        let property = member.declName.baseName
        guard ["isRegularFile": "true", "isSymbolicLink": "false"][property.text] == literal else { return nil }
        tested.insert(property.text)
        references += [Reference(equality, "==(_:_:)", modules: ["Swift"]), Reference(property, property.text)]
    }
    return tested.count == 2 ? references : nil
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

private extension FunctionCallExprSyntax {
    func onlyArgument(named name: String) -> ExprSyntax? {
        guard trailingClosure == nil, let argument = arguments.onlyElement, argument.label?.text == name
        else { return nil }
        return argument.expression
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
