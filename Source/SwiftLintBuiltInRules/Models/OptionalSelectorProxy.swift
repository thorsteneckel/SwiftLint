import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Resolves the forwarding override, delegate requirement and target witness within one source file.
struct OptionalSelectorProxy {
    let path: URL
    let arguments: [String]
    let classes: [ClassDeclSyntax]
    let protocols: [ProtocolDeclSyntax]
    let extensions: [ExtensionDeclSyntax]
    let bytes: [UInt8]

    func missingResponses(in proxy: ClassDeclSyntax) -> [TokenSyntax] {
        let visibility = proxy.modifiers.map(\.name.text)
        guard proxy.attributes.isEmpty, visibility.contains("final"),
              visibility.contains("private") || visibility.contains("fileprivate"),
              proxy.parent?.parent?.parent?.is(SourceFileSyntax.self) == true,
              let inherited = proxy.inheritanceClause?.inheritedTypes, inherited.count > 1,
              directlyInheritsNSObject(proxy), !mayExtend(proxy),
              let entries = allowedMembers(of: proxy),
              let forwarding = entries.first(where: { $0.name.text == "forwardingTarget" }),
              overrides(forwarding.name).contains("c:objc(cs)NSObject(im)forwardingTargetForSelector:"),
              entries.filter({ $0.name.text == "responds" }).allSatisfy(omitsResponse),
              let selector = forwarding.signature.parameterClause.parameters.onlyElement else { return [] }
        let parameter = selector.secondName ?? selector.firstName
        var seen = Set<String>()
        var positions = [TokenSyntax]()
        for branch in OptionalSelectorBranch.branches(in: forwarding) {
            guard selects(branch.parameter, declaration: parameter),
                  branch.usesStandardComparison(in: path, arguments: arguments, bytes: bytes) else { break }
            let name = branch.member.declName.baseName
            guard let callback = requirement(for: branch.member, on: proxy),
                  seen.insert(callback).inserted, !entries.contains(where: { $0.name.text == name.text }),
                  let target = backingType(for: branch.receiver, on: proxy), directlyInheritsNSObject(target),
                  target.memberBlock.members.contains(where: { member in
                      guard let method = member.decl.as(FunctionDeclSyntax.self), method.name.text == name.text,
                            !method.modifiers.contains(where: { $0.name.text == "override" }) else { return false }
                      return overrides(method.name) == [callback]
                  }) else { continue }
            positions.append(name)
        }
        return positions
    }

    private func allowedMembers(of proxy: ClassDeclSyntax) -> [FunctionDeclSyntax]? {
        let dynamicSelectors = ["resolveInstanceMethod", "instancesRespond", "methodSignature", "forwardInvocation"]
        var functions = [FunctionDeclSyntax]()
        for item in proxy.memberBlock.members {
            if let method = item.decl.as(FunctionDeclSyntax.self), method.attributes.isEmpty,
               !dynamicSelectors.contains(method.name.text) {
                functions.append(method)
            } else if let property = item.decl.as(VariableDeclSyntax.self), property.attributes.isEmpty {
                continue
            } else if !item.decl.is(InitializerDeclSyntax.self) {
                return nil
            }
        }
        return functions
    }

    private func directlyInheritsNSObject(_ type: ClassDeclSyntax) -> Bool {
        guard let token = type.inheritanceClause?.inheritedTypes.first?.type.lastToken(viewMode: .sourceAccurate),
              token.text == "NSObject" else { return false }
        return cursor(token)?["key.usr"] as? String == "c:objc(cs)NSObject"
    }

    private func mayExtend(_ type: ClassDeclSyntax) -> Bool {
        guard !extensions.isEmpty else { return false }
        guard let owner = cursor(type.name)?["key.typeusr"] as? String else { return true }
        return extensions.contains { ext in
            guard let token = ext.extendedType.lastToken(viewMode: .sourceAccurate),
                  let extended = cursor(token)?["key.typeusr"] as? String else { return true }
            return extended == owner
        }
    }

    private func requirement(for member: MemberAccessExprSyntax, on proxy: ClassDeclSyntax) -> String? {
        guard let base = member.base?.as(DeclReferenceExprSyntax.self)?.baseName,
              let delegate = protocols.first(where: {
                  $0.name.text == base.text && selects(base, declaration: $0.name)
              }),
              proxy.inheritanceClause?.inheritedTypes.contains(where: {
                  guard let name = $0.type.lastToken(viewMode: .sourceAccurate), name.text == base.text
                  else { return false }
                  return selects(name, declaration: delegate.name)
              }) == true else { return nil }
        let name = member.declName.baseName
        for item in delegate.memberBlock.members {
            guard let method = item.decl.as(FunctionDeclSyntax.self), method.name.text == name.text,
                  method.modifiers.contains(where: { $0.name.text == "optional" }),
                  method.attributes.allSatisfy({ attr in
                      let objc = attr.as(AttributeSyntax.self)
                      return objc?.attributeName.trimmedDescription == "objc" && objc?.arguments == nil
                  }), selects(name, declaration: method.name) else { continue }
            return cursor(name)?["key.usr"] as? String
        }
        return nil
    }

    private func backingType(for token: TokenSyntax, on proxy: ClassDeclSyntax) -> ClassDeclSyntax? {
        for item in proxy.memberBlock.members {
            guard let storage = item.decl.as(VariableDeclSyntax.self), storage.bindingSpecifier.text == "let",
                  storage.attributes.isEmpty,
                  storage.modifiers.allSatisfy({ ["private", "fileprivate"].contains($0.name.text) }),
                  let binding = storage.bindings.onlyElement, binding.accessorBlock == nil,
                  let property = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  property.text == token.text, selects(token, declaration: property) else { continue }
            let type: TokenSyntax?
            if let annotation = binding.typeAnnotation {
                type = annotation.type.as(IdentifierTypeSyntax.self)?.name
            } else {
                type = binding.initializer?.value.as(FunctionCallExprSyntax.self)?
                    .calledExpression.as(DeclReferenceExprSyntax.self)?.baseName
            }
            guard let type else { return nil }
            return classes.first {
                $0.name.text == type.text && $0.modifiers.contains(where: { $0.name.text == "final" }) &&
                    selects(type, declaration: $0.name)
            }
        }
        return nil
    }

    private func omitsResponse(_ method: FunctionDeclSyntax) -> Bool {
        guard overrides(method.name).contains("c:objc(pl)NSObject(im)respondsToSelector:"),
              let item = method.body?.statements.onlyElement?.item,
              let result = item.as(ReturnStmtSyntax.self)?.expression ?? item.as(ExprSyntax.self) else { return false }
        if result.as(BooleanLiteralExprSyntax.self)?.literal.text == "false" {
            return true
        }
        guard let call = result.as(FunctionCallExprSyntax.self),
              let access = call.calledExpression.as(MemberAccessExprSyntax.self),
              access.base?.is(SuperExprSyntax.self) == true,
              let arg = call.arguments.onlyElement?.expression.as(DeclReferenceExprSyntax.self),
              let param = method.signature.parameterClause.parameters.onlyElement,
              selects(arg.baseName, declaration: param.secondName ?? param.firstName) else { return false }
        return cursor(access.declName.baseName)?["key.usr"] as? String == "c:objc(pl)NSObject(im)respondsToSelector:"
    }

    private func cursor(_ token: TokenSyntax) -> [String: any SourceKitRepresentable]? {
        try? Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
        ).sendIfNotDisabled()
    }

    private func selects(_ token: TokenSyntax, declaration: TokenSyntax) -> Bool {
        guard let info = cursor(token), path.matchesSourceKitFilePath(info["key.filepath"] as? String),
              let offset = info["key.offset"] as? Int64 else { return false }
        return offset == declaration.positionAfterSkippingLeadingTrivia.utf8Offset
    }

    private func overrides(_ token: TokenSyntax) -> [String] {
        let results = cursor(token)?["key.overrides"] as? [[String: any SourceKitRepresentable]]
        return results?.compactMap { $0["key.usr"] as? String } ?? []
    }
}
