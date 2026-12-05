import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct PropertyGetterMethodNameRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "property_getter_method_name",
        name: "Property Getter Method Name",
        description: "Use a property for a get-prefixed method that only reads a stored value",
        rationale: """
            A read of an ordinary stored property has a predictable cost and can use Swift property syntax.
            Keep verb names for actions such as fetching, computing or mutating state. Check module-internal
            getters and get_ spellings when their signature is free to change. Public API, protocol
            witnesses, Objective-C entry points and methods used as function values retain their contract.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "struct Entry { let text: String; func getCount() -> Int { text.count } }",
            "struct Entry { let text: String; public func getText() -> String { text } }",
        ]),
        triggeringExamples: #examples([
            "struct Entry { let text: String; func ↓getText() -> String { text } }",
            "struct Entry { let stored = 1; fileprivate func ↓get_count() -> Int { return self.stored } }",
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
        let candidates = visitor.candidates.compactMap { candidate -> (Candidate, String)? in
            candidate.resolvedUSR(in: path, arguments: compilerArguments).map { (candidate, $0) }
        }
        guard candidates.isNotEmpty, !compilerArguments.contains("-filelist"),
              !compilerArguments.contains(where: { $0.hasPrefix("@") }) else { return [] }
        let names = Set(candidates.map(\.0.method.name.getterName))
        guard let excluded = Self.exclusions(for: names, file: file, path: path, compilerArguments: compilerArguments)
        else { return [] }
        return candidates.compactMap { candidate, usr in
            guard !excluded.usrs.contains(usr), !excluded.names.contains(candidate.method.name.getterName)
            else { return nil }
            let location = Location(file: file, position: candidate.method.name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}

private extension PropertyGetterMethodNameRule {
    static func exclusions(
        for names: Set<String>, file: SwiftLintFile, path: URL, compilerArguments: [String]
    ) -> (usrs: Set<String>, names: Set<String>)? {
        var excludedUSRs = Set<String>()
        var unresolvedNames = Set<String>()
        let inputs = Set(compilerArguments.filter { $0.hasSuffix(".swift") }).union([path.filepath])
        for input in inputs {
            let url = URL(fileURLWithPath: input)
            guard let source = input == path.filepath ? file : SwiftLintFile(path: url) else { return nil }
            guard source.contents.contains("extension") || names.contains(where: { source.contents.contains($0) })
            else { continue }
            let uses = ValueUses(viewMode: .sourceAccurate)
            uses.names = names
            uses.walk(source.syntaxTree)
            if uses.hasConformance {
                guard let witnesses = url.methodWitnessUSRs(compilerArguments: compilerArguments) else { return nil }
                excludedUSRs.formUnion(witnesses)
            }
            for use in uses.references {
                if let usr = use.getterSymbol(in: url, arguments: compilerArguments)?.symbolIdentifier {
                    excludedUSRs.insert(usr)
                } else {
                    unresolvedNames.insert(use.getterName)
                }
            }
        }
        return (excludedUSRs, unresolvedNames)
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: FunctionDeclSyntax) {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
        }
    }

    final class ValueUses: SyntaxVisitor {
        var names = Set<String>()
        var references = [TokenSyntax]()
        var hasConformance = false

        override func visitPost(_ node: ExtensionDeclSyntax) {
            if node.inheritanceClause != nil {
                hasConformance = true
            }
        }

        override func visitPost(_ node: DeclReferenceExprSyntax) {
            guard names.contains(node.baseName.getterName) else { return }
            let member = node.parent?.as(MemberAccessExprSyntax.self)
            let expression = member.flatMap { $0.declName.id == node.id ? Syntax($0) : nil } ?? Syntax(node)
            if let call = expression.parent?.as(FunctionCallExprSyntax.self),
               call.calledExpression.id == expression.id {
                return
            }
            references.append(node.baseName)
        }
    }

    struct Candidate {
        let method: FunctionDeclSyntax
        let result: TypeSyntax
        let use: TokenSyntax
        let field: PatternBindingSyntax

        init?(_ method: FunctionDeclSyntax) {
            let name = method.name.getterName
            let snake = name.hasPrefix("get_") && name.count > 4
            guard snake || (name.hasPrefix("get") && name.dropFirst(3).first?.isUppercase == true),
                  method.attributes.isEmpty,
                  method.modifiers.allSatisfy({ ["internal", "fileprivate", "final"].contains($0.name.text) ||
                      (snake && $0.name.text == "private")
                  }),
                  method.genericParameterClause == nil, method.genericWhereClause == nil,
                  method.signature.parameterClause.parameters.isEmpty, method.signature.effectSpecifiers == nil,
                  let result = method.signature.returnClause?.type, let statement = method.body?.statements.onlyElement,
                  let expression = statement.item.as(ReturnStmtSyntax.self)?.expression ??
                    statement.item.as(ExprSyntax.self),
                  let use = Self.reference(in: expression),
                  let block = method.parent?.parent?.parent?.as(MemberBlockSyntax.self), Self.hasPlainOwner(block),
                  let field = block.members.lazy.compactMap({ Self.storage($0, named: use.text) }).first
            else { return nil }
            self.method = method
            self.result = result
            self.use = use
            self.field = field
        }

        func resolvedUSR(in path: URL, arguments: [String]) -> String? {
            guard let methodSymbol = method.name.getterSymbol(in: path, arguments: arguments),
                  methodSymbol.kind == "source.lang.swift.decl.function.method.instance",
                  methodSymbol.value["key.overrides"] == nil,
                  let property = use.getterSymbol(in: path, arguments: arguments),
                  property.kind == "source.lang.swift.ref.var.instance",
                  let source = property.value["key.filepath"] as? String,
                  source == path.filepath || URL(fileURLWithPath: source).resolvingSymlinksInPath() ==
                      path.resolvingSymlinksInPath(),
                  let declared = field.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let offset = property.value["key.offset"] as? Int64,
                  offset == Int64(declared.positionAfterSkippingLeadingTrivia.utf8Offset)
            else { return nil }
            if let written = field.typeAnnotation?.type {
                guard written.trimmedDescription.utf8.elementsEqual(result.trimmedDescription.utf8) else { return nil }
            } else {
                guard let name = result.as(IdentifierTypeSyntax.self)?.name ?? result.as(MemberTypeSyntax.self)?.name,
                      let primitive = name.getterSymbol(in: path, arguments: arguments)?.symbolIdentifier,
                      ["s:SS", "s:Si", "s:Sb", "s:Sd", "s:Sf", "s:Su"].contains(primitive),
                      let type = property.value["key.typeusr"] as? String,
                      type == "$s" + primitive.dropFirst(2) + "D" else { return nil }
            }
            return methodSymbol.symbolIdentifier
        }

        private static func hasPlainOwner(_ block: MemberBlockSyntax) -> Bool {
            if let value = block.parent?.as(StructDeclSyntax.self) {
                return value.attributes.isEmpty && value.parent?.parent?.parent?.is(SourceFileSyntax.self) == true
            }
            guard let owner = block.parent?.as(ClassDeclSyntax.self), owner.attributes.isEmpty,
                  owner.inheritanceClause == nil, owner.modifiers.contains(where: { $0.name.text == "final" })
            else { return false }
            return owner.parent?.parent?.parent?.is(SourceFileSyntax.self) == true
        }

        private static func storage(_ item: MemberBlockItemSyntax, named name: String) -> PatternBindingSyntax? {
            guard let decl = item.decl.as(VariableDeclSyntax.self), decl.attributes.isEmpty,
                  decl.modifiers.allSatisfy({ modifier in
                      ["private", "fileprivate", "internal", "public", "package"].contains(modifier.name.text)
                  }),
                  let field = decl.bindings.onlyElement, field.accessorBlock == nil,
                  let identifier = field.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  identifier.text.utf8.elementsEqual(name.utf8) else { return nil }
            return field
        }

        private static func reference(in expression: ExprSyntax) -> TokenSyntax? {
            if let reference = expression.as(DeclReferenceExprSyntax.self) {
                return reference.baseName
            }
            guard let access = expression.as(MemberAccessExprSyntax.self),
                  access.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" else { return nil }
            return access.declName.baseName
        }
    }
}

private extension TokenSyntax {
    var getterName: String { text.trimmingCharacters(in: CharacterSet(charactersIn: "`")) }

    func getterSymbol(in path: URL, arguments: [String]) -> SourceKittenDictionary? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
    }
}
