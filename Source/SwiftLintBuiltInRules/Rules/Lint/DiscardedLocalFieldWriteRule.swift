import Foundation
import SourceKittenFramework
import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

struct DiscardedLocalFieldWriteRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "discarded_local_field_write",
        name: "Discarded Local Field Write",
        description: "The final assignment changes a local struct copy whose new value is never read",
        rationale: """
            Copying a struct parameter into a local variable gives the local its own stored fields.
            Assigning a plain scalar to one of them immediately before leaving a function has no effect outside it.
            The analyzer checks the field declaration, the source of the assigned value, and earlier uses of the copy.
            Passing the copy by reference, capturing it, returning it, or invoking a setter changes the analysis.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            struct Sample { var count: Int }
            func f(_ input: Sample) -> Sample {
                var copy = input
                copy.count = 1
                return copy
            }
            """,
            """
            struct Sample { var count: Int { didSet { print(count) } } }
            func f(_ input: Sample) {
                var copy = input
                copy.count = 1
            }
            """,
            """
            struct Sample { var count: Int }
            func f(_ input: Sample) {
                var copy = input
                defer { print(copy.count) }
                copy.count = 1
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            struct Sample { var count: Int }
            func f(_ input: Sample, _ next: Int) {
                var copy = input
                print(copy.count)
                copy.↓count = next
            }
            """,
            """
            struct Flags { var enabled: Bool }
            func f(_ original: Flags) {
                var copy = original
                copy.↓enabled = true
                return
            }
            """,
            """
            struct Point { var x: Double }
            func f(_ original: Point) {
                var copy = original
                let previous = copy.x
                print(previous)
                copy.↓x = -2.5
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
        guard visitor.sites.isNotEmpty, visitor.fields.isNotEmpty,
              path.passesSourceKitTypeChecking(compilerArguments: compilerArguments) else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.sites.compactMap { site in
            guard site.isUnobservable(fields: visitor.fields, types: types, path: path, arguments: compilerArguments)
            else { return nil }
            let position = site.field.declName.baseName.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var sites = [Site]()
        var fields = Set<Int>()

        override func visitPost(_ node: StructDeclSyntax) {
            guard node.attributes.isEmpty, node.genericParameterClause == nil, node.inheritanceClause == nil,
                  node.parent?.parent?.parent?.is(SourceFileSyntax.self) == true else { return }
            for member in node.memberBlock.members {
                guard let variable = member.decl.as(VariableDeclSyntax.self), variable.attributes.isEmpty,
                      variable.modifiers.allSatisfy({ ["private", "fileprivate", "internal", "package", "public"]
                              .contains($0.name.text)
                      }) else { continue }
                for binding in variable.bindings where binding.accessorBlock == nil {
                    if let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier {
                        fields.insert(name.positionAfterSkippingLeadingTrivia.utf8Offset)
                    }
                }
            }
        }

        override func visitPost(_ node: FunctionDeclSyntax) {
            if let site = Site(node) {
                sites.append(site)
            }
        }
    }
}

private struct Site {
    let field: MemberAccessExprSyntax
    let value: ExprSyntax
    let reads: [Read]

    init?(_ function: FunctionDeclSyntax) {
        guard function.attributes.isEmpty, let body = function.body, !body.hasError,
              !body.tokens(viewMode: .sourceAccurate).contains(where: {
                  [.atSign, .pound, .poundIf].contains($0.tokenKind)
              }) else { return nil }
        var items = body.statements[...]
        if let end = items.last?.item.as(ReturnStmtSyntax.self), end.expression == nil {
            items = items.dropLast()
        }
        guard let final = items.last?.item.as(InfixOperatorExprSyntax.self),
              final.operator.is(AssignmentExprSyntax.self),
              let field = final.leftOperand.as(MemberAccessExprSyntax.self), let base = field.base,
              let name = base.as(DeclReferenceExprSyntax.self)?.baseName,
              let pattern = base.localDeclaration?.as(IdentifierPatternSyntax.self),
              let binding = pattern.parent?.as(PatternBindingSyntax.self), binding.accessorBlock == nil,
              binding.initializer?.value.plainParameter != nil,
              let variable = binding.parent?.parent?.as(VariableDeclSyntax.self), variable.bindings.count == 1,
              variable.bindingSpecifier.tokenKind == .keyword(.var), variable.attributes.isEmpty,
              variable.modifiers.isEmpty,
              let item = variable.parent?.as(CodeBlockItemSyntax.self), item.parent?.id == body.statements.id,
              final.rightOperand.isScalarOperand else { return nil }
        var reads = [Read]()
        for earlier in items.dropLast() where earlier.id != item.id && earlier.mentions(name) {
            guard let read = Read(earlier), read.field.base?.localDeclaration?.id == pattern.id else { return nil }
            reads.append(read)
        }
        self.field = field
        value = final.rightOperand
        self.reads = reads
    }

    func isUnobservable(fields: Set<Int>, types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
        let scalars: Set<String> = [
            "Swift.Bool",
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
            "Swift.Float16",
            "Swift.Float",
            "Swift.Double",
            "Swift.Float80",
        ]
        guard let scalar = types[field], scalars.contains(scalar), types[value] == scalar,
              field.isStored(in: fields, path: path, arguments: arguments) else { return false }
        if let signed = value.as(PrefixOperatorExprSyntax.self),
           !signed.operator.refersToStandardLibrarySymbol(
               named: String(scalar.dropFirst("Swift.".count)), in: path, compilerArguments: arguments
           ) {
            return false
        }
        return reads.allSatisfy { read in
            guard let type = types[read.field], scalars.contains(type),
                  read.field.isStored(in: fields, path: path, arguments: arguments)
            else { return false }
            guard let call = read.printFunction else { return true }
            return call.refersToStandardLibrarySymbol(
                named: "print(_:separator:terminator:)", in: path, compilerArguments: arguments
            )
        }
    }
}

private struct Read {
    let printFunction: TokenSyntax?
    let field: MemberAccessExprSyntax

    init?(_ item: CodeBlockItemSyntax) {
        if let constant = item.item.as(VariableDeclSyntax.self), constant.bindingSpecifier.tokenKind == .keyword(.let),
           constant.attributes.isEmpty, constant.modifiers.isEmpty, let binding = constant.bindings.onlyElement,
           binding.accessorBlock == nil, let field = binding.initializer?.value.as(MemberAccessExprSyntax.self) {
            self.field = field
            printFunction = nil
            return
        }
        guard let call = item.item.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let function = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                  call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
              function.text == "print", let argument = call.arguments.onlyElement, argument.label == nil,
              let field = argument.expression.as(MemberAccessExprSyntax.self) else { return nil }
        self.field = field
        printFunction = function
    }
}

private extension CodeBlockItemSyntax {
    func mentions(_ name: TokenSyntax) -> Bool {
        let quotes = CharacterSet(charactersIn: "`")
        let unquoted = name.text.trimmingCharacters(in: quotes)
        return tokens(viewMode: .sourceAccurate).contains {
            if case .identifier = $0.tokenKind {
                return $0.text.trimmingCharacters(in: quotes) == unquoted
            }
            return false
        }
    }
}

private extension ExprSyntax {
    var localDeclaration: Syntax? {
        guard let name = `as`(DeclReferenceExprSyntax.self)?.baseName, let identifier = Identifier(name)
        else { return nil }
        for result in lookup(identifier) {
            switch result {
            case let .fromScope(_, names): return names.first.map { Syntax($0.syntax) }
            case .lookForImplicitClosureParameters: continue
            default: return nil
            }
        }
        return nil
    }

    var plainParameter: FunctionParameterSyntax? {
        guard let parameter = localDeclaration?.as(FunctionParameterSyntax.self), parameter.attributes.isEmpty,
              !parameter.type.is(AttributedTypeSyntax.self) else { return nil }
        return parameter
    }

    var isScalarOperand: Bool {
        if let prefix = `as`(PrefixOperatorExprSyntax.self) {
            return prefix.operator.text == "-" && (prefix.expression.is(IntegerLiteralExprSyntax.self) ||
                prefix.expression.is(FloatLiteralExprSyntax.self))
        }
        return `is`(BooleanLiteralExprSyntax.self) || `is`(IntegerLiteralExprSyntax.self) ||
            `is`(FloatLiteralExprSyntax.self) || plainParameter != nil
    }
}

private extension MemberAccessExprSyntax {
    func isStored(in fields: Set<Int>, path: URL, arguments: [String]) -> Bool {
        let offset = ByteCount(declName.baseName.positionAfterSkippingLeadingTrivia.utf8Offset)
        let request = Request.cursorInfoWithoutSymbolGraph(file: path.filepath, offset: offset, arguments: arguments)
        guard let info = try? request.sendIfNotDisabled(),
              info["key.kind"]?.isEqualTo("source.lang.swift.ref.var.instance") == true,
              let source = info["key.filepath"] as? String, let declaration = info["key.offset"] as? Int64,
              source == path.filepath ||
                  URL(fileURLWithPath: source).resolvingSymlinksInPath() == path.resolvingSymlinksInPath()
        else { return false }
        return fields.contains(Int(declaration))
    }
}
