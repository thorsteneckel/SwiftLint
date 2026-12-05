import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct MutableFoundationArrayEnumerationRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "mutable_foundation_array_enumeration",
        name: "Mutable Foundation Array Enumeration",
        description: "Move this removal outside the enumeration of the same mutable Foundation array",
        rationale: """
            Foundation requires a mutable NSArray subclass to keep its contents stable during enumeration.
            Select the objects to remove first, or enumerate an independent snapshot. This analyzer checks a
            direct Swift for-in loop or a Foundation array enumerator on Apple platforms, including removals
            through a local immutable alias. A Swift Array has different iteration and value semantics.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func purge(_ objects: NSMutableArray) {
                for value in objects.objectEnumerator().allObjects { objects.remove(value) }
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func purge(_ objects: NSMutableArray) {
                for value in objects { objects.↓remove(value) }
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
            """
            import Foundation
            func purge(_ objects: NSMutableArray) {
                let enumerator = objects.objectEnumerator()
                while let value = enumerator.nextObject() { objects.↓removeObject(identicalTo: value) }
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let finder = Visitor(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        guard finder.loops.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return finder.loops.compactMap { loop in
            guard loop.enumeratesRemovalTarget(types: types, path: path, arguments: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: loop.removal.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var loops = [FoundationArrayLoop]()

        override func visitPost(_ function: FunctionDeclSyntax) {
            var scope = ArrayEnumerationScope()
            for parameter in function.signature.parameterClause.parameters where parameter.modifiers.isEmpty {
                guard ["NSArray", "NSMutableArray", "Foundation.NSArray", "Foundation.NSMutableArray"]
                    .contains(parameter.type.trimmedDescription) else { continue }
                let name = parameter.secondName ?? parameter.firstName
                scope.bindings[name.text] = ArrayBinding(name)
            }
            for item in function.body?.statements ?? [] {
                if let declaration = item.item.as(VariableDeclSyntax.self) {
                    scope.record(declaration)
                } else if let loop = FoundationArrayLoop(item: item, scope: scope) {
                    loops.append(loop)
                }
            }
        }
    }
}

private struct ArrayBinding {
    let root: TokenSyntax
    let declaration: TokenSyntax
    let references: [(TokenSyntax, TokenSyntax)]

    init(_ name: TokenSyntax) {
        root = name
        declaration = name
        references = []
    }

    init(_ name: TokenSyntax, aliasing source: TokenSyntax, binding: Self) {
        root = binding.root
        declaration = name
        references = binding.references + [(source, binding.declaration)]
    }
}

private struct ArrayEnumerationScope {
    var bindings = [String: ArrayBinding]()
    var cursors = [String: (name: TokenSyntax, enumeration: ArrayEnumeration)]()

    mutating func record(_ declaration: VariableDeclSyntax) {
        for binding in declaration.bindings {
            guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier else { continue }
            let initial = binding.initializer?.value
            let reference = initial?.as(DeclReferenceExprSyntax.self)?.baseName
            let alias = reference.flatMap { bindings[$0.text] }
            bindings[name.text] = nil
            cursors[name.text] = nil
            guard declaration.bindingSpecifier.tokenKind == .keyword(.let), binding.accessorBlock == nil,
                  let initial else { continue }
            if let reference, let alias {
                bindings[name.text] = ArrayBinding(name, aliasing: reference, binding: alias)
            } else {
                bindings[name.text] = ArrayBinding(name)
            }
            if let enumeration = ArrayEnumeration(initial), enumeration.method != nil {
                cursors[name.text] = (name, enumeration)
            }
        }
    }
}

private struct ArrayEnumeration {
    let array: DeclReferenceExprSyntax
    let method: TokenSyntax?

    init?(_ source: ExprSyntax) {
        if let reference = source.as(DeclReferenceExprSyntax.self) {
            array = reference
            method = nil
        } else {
            guard let call = source.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
                  call.trailingClosure == nil,
                  let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  ["objectEnumerator", "reverseObjectEnumerator"].contains(member.declName.baseName.text),
                  let reference = member.base?.as(DeclReferenceExprSyntax.self) else { return nil }
            array = reference
            method = member.declName.baseName
        }
    }
}

private struct FoundationArrayLoop {
    let enumeration: ArrayEnumeration
    let removal: TokenSyntax
    let removalSelector: String
    let target: DeclReferenceExprSyntax
    let references: [(TokenSyntax, TokenSyntax)]
    let nextObject: TokenSyntax?

    init?(item: CodeBlockItemSyntax, scope: ArrayEnumerationScope) {
        let body: CodeBlockSyntax
        let element: TokenSyntax
        var checks = [(TokenSyntax, TokenSyntax)]()
        if let loop = item.item.as(ForStmtSyntax.self), loop.caseKeyword == nil, loop.awaitKeyword == nil,
           let name = loop.pattern.as(IdentifierPatternSyntax.self)?.identifier,
           let source = ArrayEnumeration(loop.sequence) {
            if source.method == nil, let cursor = scope.cursors[source.array.baseName.text] {
                enumeration = cursor.enumeration
                checks.append((source.array.baseName, cursor.name))
            } else {
                enumeration = source
            }
            nextObject = nil
            element = name
            body = loop.body
        } else {
            guard let loop = item.item.as(WhileStmtSyntax.self),
                  let binding = loop.conditions.onlyElement?.condition.as(OptionalBindingConditionSyntax.self),
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let call = binding.initializer?.value.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
                  let method = call.calledExpression.as(MemberAccessExprSyntax.self),
                  method.declName.baseName.text == "nextObject",
                  let cursor = method.base?.as(DeclReferenceExprSyntax.self),
                  let saved = scope.cursors[cursor.baseName.text]
            else { return nil }
            enumeration = saved.enumeration
            nextObject = method.declName.baseName
            checks.append((cursor.baseName, saved.name))
            element = name
            body = loop.body
        }
        guard let call = body.arrayRemoval, let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              let target = member.base?.as(DeclReferenceExprSyntax.self),
              let selector = call.arrayRemovalSelector, let from = scope.bindings[enumeration.array.baseName.text],
              let destination = scope.bindings[target.baseName.text], from.root.position == destination.root.position
        else { return nil }
        if let arg = call.arguments.first {
            guard let value = arg.expression.as(DeclReferenceExprSyntax.self), value.baseName.text == element.text
            else { return nil }
            checks.append((value.baseName, element))
        }
        references = checks + from.references + destination.references +
            [(enumeration.array.baseName, from.declaration), (target.baseName, destination.declaration)]
        removal = member.declName.baseName
        removalSelector = selector
        self.target = target
    }

    func enumeratesRemovalTarget(types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
        guard let array = types[enumeration.array], ["Foundation.NSArray", "Foundation.NSMutableArray"].contains(array),
              types[target] == "Foundation.NSMutableArray",
              removal.matchesArraySelector("NSMutableArray", removalSelector, path: path, arguments: arguments)
        else { return false }
        if let method = enumeration.method,
           !method.matchesArraySelector("NSArray", method.text, path: path, arguments: arguments) {
            return false
        }
        if let nextObject,
           !nextObject.matchesArraySelector("NSEnumerator", "nextObject", path: path, arguments: arguments) {
            return false
        }
        return references.allSatisfy { reference, declaration in
            guard let usr = declaration.arrayEnumerationInfo(path: path, arguments: arguments)?["key.usr"] as? String
            else { return false }
            return reference.arrayEnumerationInfo(path: path, arguments: arguments)?["key.usr"]?.isEqualTo(usr) == true
        }
    }
}

private extension CodeBlockSyntax {
    var arrayRemoval: FunctionCallExprSyntax? {
        guard let item = statements.onlyElement?.item else { return nil }
        if let call = item.as(FunctionCallExprSyntax.self) {
            return call
        }
        guard let branch = item.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self), branch.elseBody == nil
        else { return nil }
        return branch.body.statements.onlyElement?.item.as(FunctionCallExprSyntax.self)
    }
}

private extension FunctionCallExprSyntax {
    var arrayRemovalSelector: String? {
        guard let member = calledExpression.as(MemberAccessExprSyntax.self), trailingClosure == nil else { return nil }
        switch member.declName.baseName.text {
        case "remove" where arguments.count == 1 && arguments.first?.label == nil: return "removeObject:"
        case "removeObject" where arguments.count == 1 && arguments.first?.label?.text == "identicalTo":
            return "removeObjectIdenticalTo:"
        case "removeAllObjects" where arguments.isEmpty: return "removeAllObjects"
        default: return nil
        }
    }
}

private extension TokenSyntax {
    func matchesArraySelector(_ owner: String, _ selector: String, path: URL, arguments: [String]) -> Bool {
        guard let info = arrayEnumerationInfo(path: path, arguments: arguments),
              let module = info["key.modulename"] as? String, module == "Foundation" || module.hasPrefix("Foundation.")
        else { return false }
        return info["key.is_system"]?.isEqualTo(true) == true &&
            info["key.usr"]?.isEqualTo("c:objc(cs)" + owner + "(im)" + selector) == true
    }

    func arrayEnumerationInfo(path: URL, arguments: [String]) -> [String: any SourceKitRepresentable]? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset), arguments: arguments
        )
        return try? request.sendIfNotDisabled()
    }
}
