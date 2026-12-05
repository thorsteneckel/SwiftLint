import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// A path-based directory listing that reconstructs file URLs, optionally warming their resource-value cache.
struct DirectoryResourceList {
    let map: FunctionCallExprSyntax
    let method: TokenSyntax
    let listing: TokenSyntax
    let manager: ExprSyntax
    let root: DeclReferenceExprSyntax
    let path: TokenSyntax
    let sorted: TokenSyntax?
    let setInitializer: TokenSyntax?
    let child: DirectoryResourceChild

    init?(_ map: FunctionCallExprSyntax) {
        guard !map.hasError, map.additionalTrailingClosures.isEmpty, let closure = map.trailingClosure,
              map.arguments.isEmpty, let member = map.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "map", let sequence = member.base?.as(FunctionCallExprSyntax.self),
              let operation = sequence.calledExpression.as(MemberAccessExprSyntax.self) else { return nil }
        let call: FunctionCallExprSyntax
        if operation.declName.baseName.text == "sorted", sequence.arguments.isEmpty, sequence.trailingClosure == nil,
           let listing = operation.base?.as(FunctionCallExprSyntax.self) {
            guard map.parent?.as(TryExprSyntax.self)?.questionOrExclamationMark?.text == "?" else { return nil }
            call = listing
            sorted = operation.declName.baseName
            setInitializer = nil
        } else {
            guard let argument = map.parent?.as(LabeledExprSyntax.self), argument.label == nil,
                  let set = argument.parent?.parent?.as(FunctionCallExprSyntax.self),
                  set.arguments.onlyElement == argument, set.trailingClosure == nil,
                  ["Set", "Swift.Set"].contains(set.calledExpression.trimmedDescription),
                  let type = set.calledExpression.lastToken(viewMode: .sourceAccurate),
                  set.parent?.as(TryExprSyntax.self)?.questionOrExclamationMark?.text == "?" else { return nil }
            call = sequence
            sorted = nil
            setInitializer = type
        }
        guard call.trailingClosure == nil, let arg = call.arguments.onlyElement, arg.label?.text == "atPath",
              let field = arg.expression.as(MemberAccessExprSyntax.self), field.declName.baseName.text == "path",
              let root = field.base?.as(DeclReferenceExprSyntax.self),
              let list = call.calledExpression.as(MemberAccessExprSyntax.self), let manager = list.base,
              list.declName.baseName.text == "contentsOfDirectory", let child = DirectoryResourceChild(closure)
        else { return nil }
        self.map = map
        method = member.declName.baseName
        listing = list.declName.baseName
        self.manager = manager
        self.root = root
        path = field.declName.baseName
        self.child = child
    }

    func resolves(
        _ file: FoundationFileSymbols, constants: FileLocalConstants, types: SourceKitExpressionTypes
    ) -> Bool {
        let arguments = file.arguments
        let url = file.path
        guard types[map] == "Swift.Array<Foundation.URL>",
              file.isKnownManager(manager, constants: constants),
              file.isFoundation(listing, owner: .manager, matching: { $0 == "contentsOfDirectory(atPath:)" }),
              file.isFoundation(path, owner: .url, matching: { $0 == "path" }),
              method.refersToStandardLibrarySymbol(named: "map(_:)", in: url, compilerArguments: arguments),
              let original = constants.initializer(for: root.baseName, in: url, arguments: arguments),
              constants.initializer(for: child.root.baseName, in: url, arguments: arguments)?.offset == original.offset,
              resolvedDirectory(file, constants: constants), child.resolves(file, types: types) else { return false }
        if let sorted {
            return sorted.refersToStandardLibrarySymbol(named: "sorted()", in: url, compilerArguments: arguments)
        }
        guard let setInitializer else { return false }
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: url.filepath, offset: ByteCount(setInitializer.positionAfterSkippingLeadingTrivia),
            arguments: arguments
        )
        guard let symbol = try? request.sendIfNotDisabled(), symbol["key.is_system"]?.isEqualTo(true) == true,
              symbol["key.usr"] as? String == "s:Sh",
              let inits = symbol["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]]
        else { return false }
        return inits.contains {
            $0["key.is_system"]?.isEqualTo(true) == true &&
                $0["key.usr"] as? String == "s:ShyShyxGqd__nc7ElementQyd__RszSTRd__lufc"
        }
    }

    private func resolvedDirectory(_ file: FoundationFileSymbols, constants: FileLocalConstants) -> Bool {
        var visited = Set<Int>()
        let source = constants.value(of: ExprSyntax(root), in: file.path, arguments: file.arguments, visited: &visited)
        guard let value = source,
              let call = value.as(FunctionCallExprSyntax.self), call.arguments.isEmpty, call.trailingClosure == nil,
              let method = call.calledExpression.as(MemberAccessExprSyntax.self), let base = method.base,
              file.absoluteFileURLs(for: base, constants: constants) != nil else { return false }
        return file.isFoundation(method.declName.baseName, owner: .url) { $0 == "resolvingSymlinksInPath()" }
    }
}

struct DirectoryResourceChild {
    let root: DeclReferenceExprSyntax
    let appending: TokenSyntax
    let warming: TokenSyntax?
    let keys: ArrayExprSyntax?

    init?(_ closure: ClosureExprSyntax) {
        guard closure.signature?.capture == nil, closure.signature?.attributes.isEmpty != false else { return nil }
        let argument: String
        switch closure.signature?.parameterClause {
        case nil: argument = "$0"
        case let .simpleInput(names)?:
            guard let name = names.onlyElement else { return nil }
            argument = name.name.text
        case let .parameterClause(clause)?:
            guard let item = clause.parameters.onlyElement, item.attributes.isEmpty, item.modifiers.isEmpty
            else { return nil }
            argument = (item.secondName ?? item.firstName).text
        @unknown default: return nil
        }
        let statements = Array(closure.statements)
        let expression: ExprSyntax?
        if statements.count == 1 {
            let item = statements[0].item
            expression = item.as(ReturnStmtSyntax.self)?.expression ?? item.as(ExprSyntax.self)
            warming = nil
            keys = nil
        } else {
            guard statements.count == 3, let decl = statements[0].item.as(VariableDeclSyntax.self),
                  decl.attributes.isEmpty,
                  decl.modifiers.isEmpty, decl.bindingSpecifier.tokenKind == .keyword(.let),
                  let binding = decl.bindings.onlyElement, binding.accessorBlock == nil,
                  let temporary = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let returned = statements[2].item.as(ReturnStmtSyntax.self)?.expression,
                  let result = returned.as(DeclReferenceExprSyntax.self),
                  result.baseName.text == temporary.text,
                  let cached = Self.cacheRead(statements[1], on: temporary.text) else { return nil }
            expression = binding.initializer?.value
            warming = cached.method
            keys = cached.keys
        }
        guard let call = expression?.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let field = call.arguments.onlyElement, field.label == nil,
              field.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == argument,
              let method = call.calledExpression.as(MemberAccessExprSyntax.self),
              method.declName.baseName.text == "appendingPathComponent",
              let root = method.base?.as(DeclReferenceExprSyntax.self)
        else { return nil }
        self.root = root
        appending = method.declName.baseName
    }

    private static func cacheRead(
        _ item: CodeBlockItemSyntax, on name: String
    ) -> (method: TokenSyntax, keys: ArrayExprSyntax)? {
        guard let assignment = item.item.as(InfixOperatorExprSyntax.self),
              assignment.operator.is(AssignmentExprSyntax.self),
              assignment.leftOperand.is(DiscardAssignmentExprSyntax.self),
              let optional = assignment.rightOperand.as(TryExprSyntax.self),
              optional.questionOrExclamationMark?.text == "?",
              let call = optional.expression.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "resourceValues",
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == name,
              let arg = call.arguments.onlyElement,
              arg.label?.text == "forKeys", let keys = arg.expression.as(ArrayExprSyntax.self), !keys.elements.isEmpty
        else { return nil }
        return (member.declName.baseName, keys)
    }

    func resolves(_ file: FoundationFileSymbols, types: SourceKitExpressionTypes) -> Bool {
        guard file.isFoundation(appending, owner: .url, matching: { $0 == "appendingPathComponent(_:)" })
        else { return false }
        guard let warming, let keys else { return true }
        return file.isFoundation(warming, owner: .url) { $0 == "resourceValues(forKeys:)" } &&
            types[keys] == "Swift.Set<Foundation.URLResourceKey>" && Self.resolvesKeys(keys, file: file)
    }

    static func resolvesKeys(_ keys: ArrayExprSyntax, file: FoundationFileSymbols) -> Bool {
        keys.elements.allSatisfy { field in
            guard let member = field.expression.as(MemberAccessExprSyntax.self), member.base == nil
            else { return false }
            let name = member.declName.baseName
            return name.refersToSystemSymbol(named: name.text, inModules: ["Foundation.NSURL", "Foundation"],
                                             in: file.path, compilerArguments: file.arguments)
        }
    }
}
