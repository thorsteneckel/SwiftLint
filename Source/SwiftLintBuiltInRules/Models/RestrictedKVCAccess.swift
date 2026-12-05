import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A Foundation KVC read or write with an explicit receiver and a statically known key.
struct RestrictedKVCAccess {
    let receiver: ExprSyntax
    let method: TokenSyntax
    let keyExpression: ExprSyntax
    let isWrite: Bool

    init?(_ call: FunctionCallExprSyntax) {
        guard !call.hasError, call.trailingClosure == nil,
              let access = call.calledExpression.as(MemberAccessExprSyntax.self), let receiver = access.base,
              let last = call.arguments.last, last.label?.text == "forKey" else { return nil }
        switch (access.declName.baseName.text, call.arguments.count) {
        case ("value", 1): isWrite = false
        case ("setValue", 2) where call.arguments.first?.label == nil: isWrite = true
        default: return nil
        }
        self.receiver = receiver
        method = access.declName.baseName
        keyExpression = last.expression
    }

    func restrictedKey(
        in source: RestrictedKVCSource, configuration: RestrictedKVCKeyConfiguration
    ) -> String? {
        var visited = Set<Int>()
        guard let type = source.types[receiver], let key = source.constants.value(
            of: keyExpression, in: source.path, arguments: source.arguments, visited: &visited
        )?.as(StringLiteralExprSyntax.self)?.representedLiteralValue, !key.isEmpty else { return nil }
        let pair = type + ":" + key
        guard !configuration.permittedKeys.contains(pair) else { return nil }
        let configured = configuration.restrictedKeys.contains(pair)
        guard configured || configuration.checkPrivateProperties,
              method.refersToSystemSymbol(named: isWrite ? "setValue(_:forKey:)" : "value(forKey:)",
                                          inModules: ["Foundation.NSKeyValueCoding"],
                                          in: source.path, compilerArguments: source.arguments),
              isExternal(to: type, in: source) else { return nil }
        if configured {
            return pair
        }
        guard let owner = source.classes.first(where: { source.type(of: $0.name) == type }),
              let property = LocalKVCProperty(key, owner: owner, extensions: source.extensions),
              property.superclass.refersToSystemSymbol(named: "NSObject", inModules: ["ObjectiveC.NSObject"],
                                                       in: source.path, compilerArguments: source.arguments),
              let declaration = property.name.parent?.parent?.parent?.parent?.as(VariableDeclSyntax.self),
              declaration.modifiers.contains(where: {
                  $0.name.text == "private" && ($0.detail == nil || (isWrite && $0.detail?.detail.text == "set"))
              }) else { return nil }
        return pair
    }

    private func isExternal(to type: String, in source: RestrictedKVCSource) -> Bool {
        for node in sequence(first: Syntax(method), next: \.parent) {
            let name: TokenSyntax
            if let owner = node.as(ClassDeclSyntax.self) {
                name = owner.name
            } else if let ext = node.as(ExtensionDeclSyntax.self) {
                guard let token = ext.extendedType.lastToken(viewMode: .sourceAccurate) else { return false }
                name = token
            } else {
                continue
            }
            guard let context = source.type(of: name), context != type else { return false }
        }
        return true
    }
}

struct RestrictedKVCSource {
    let path: URL
    let arguments: [String]
    let types: SourceKitExpressionTypes
    let constants: FileLocalConstants
    let classes: [ClassDeclSyntax]
    let extensions: [ExtensionDeclSyntax]

    func type(of declaration: TokenSyntax) -> String? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(declaration.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(), let module = info["key.modulename"] as? String,
              let type = info["key.typename"] as? String, type.hasSuffix(".Type") else { return nil }
        return module + "." + type.dropLast(".Type".count)
    }
}
