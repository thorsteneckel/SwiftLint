import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Objective-C name lookup on a file-private final NSObject with a directly declared dynamic property.
struct LocalKVCProperty {
    let name: TokenSyntax
    let type: TypeSyntax
    let superclass: TokenSyntax

    init?(_ key: String, owner: ClassDeclSyntax, extensions: [ExtensionDeclSyntax]) {
        guard owner.attributes.isEmpty,
              owner.modifiers.contains(where: { ["private", "fileprivate"].contains($0.name.text) }),
              owner.modifiers.contains(where: { $0.name.text == "final" }),
              let parent = owner.inheritanceClause?.inheritedTypes.onlyElement?.type,
              let superclass = parent.lastToken(viewMode: .sourceAccurate), superclass.text == "NSObject",
              !extensions.contains(where: {
                  $0.extendedType.lastToken(viewMode: .sourceAccurate)?.text == owner.name.text
              })
        else { return nil }
        let members = owner.memberBlock.members
        let reserved = Self.competingSelectors(key)
        guard !members.contains(where: { Self.competing($0.decl, key: key, reserved: reserved) }),
              !extensions.contains(where: { ext in
                  ext.memberBlock.members.contains { Self.competing($0.decl, key: key, reserved: reserved) }
              }) else { return nil }
        let excluded = ["static", "class", "nonisolated", "override"]
        for item in members {
            guard let variable = item.decl.as(VariableDeclSyntax.self),
                  variable.bindingSpecifier.tokenKind == .keyword(.var),
                  variable.modifiers.contains(where: { $0.name.text == "dynamic" }),
                  !variable.modifiers.contains(where: { excluded.contains($0.name.text) }),
                  let attribute = variable.attributes.onlyElement?.as(AttributeSyntax.self),
                  attribute.attributeName.trimmedDescription == "objc", attribute.arguments == nil,
                  let binding = variable.bindings.onlyElement, binding.accessorBlock == nil,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  name.text == key, let type = binding.typeAnnotation?.type else { continue }
            self.name = name
            self.type = type
            self.superclass = superclass
            return
        }
        return nil
    }

    private static func competingSelectors(_ key: String) -> Set<String> {
        let title = key.prefix(1).uppercased() + key.dropFirst()
        return [
            key,
            "get" + title,
            "is" + title,
            "_get" + title,
            "_" + key,
            "set" + title,
            "_set" + title,
            "validate" + title,
            "value",
            "setValue",
            "validateValue",
            "accessInstanceVariablesDirectly",
            "valueForUndefinedKey",
            "setNilValueForKey",
        ]
    }

    private static func competing(_ decl: DeclSyntax, key: String, reserved: Set<String>) -> Bool {
        if let function = decl.as(FunctionDeclSyntax.self) {
            if reserved.contains(function.name.text) {
                return true
            }
            return function.attributes.contains { element in
                guard let attr = element.as(AttributeSyntax.self) else { return true }
                return attr.attributeName.trimmedDescription == "objc" && attr.arguments != nil
            }
        }
        if let variable = decl.as(VariableDeclSyntax.self) {
            return variable.attributes.contains { element in
                guard let attr = element.as(AttributeSyntax.self) else { return true }
                return attr.attributeName.trimmedDescription == "objc" && attr.arguments != nil
            } || variable.bindings.contains { binding in
                guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else { return true }
                return reserved.contains(name) && (name != key || binding.accessorBlock != nil)
            }
        }
        return decl.is(IfConfigDeclSyntax.self) || decl.is(MacroExpansionDeclSyntax.self)
    }

    static func canonicalType(_ type: TypeSyntax, path: URL, arguments: [String]) -> String? {
        let optional = type.as(OptionalTypeSyntax.self)
        let base = optional?.wrappedType ?? type
        guard base.is(IdentifierTypeSyntax.self) || base.is(MemberTypeSyntax.self),
              let name = base.lastToken(viewMode: .sourceAccurate) else { return nil }
        let module: (swiftName: String, sources: Set<String>)
        switch name.text {
        case "String", "Bool", "Int": module = ("Swift", ["Swift"])
        case "NSString": module = ("Foundation", ["Foundation.NSString"])
        case "NSNumber": module = ("Foundation", ["Foundation.NSValue", "Foundation.NSNumber"])
        default: return nil
        }
        guard name.refersToSystemSymbol(
            named: name.text, inModules: module.sources, in: path, compilerArguments: arguments
        ) else { return nil }
        let wrapped = module.swiftName + "." + name.text
        return optional == nil ? wrapped : "Swift.Optional<\(wrapped)>"
    }

    static func selects(_ ref: TokenSyntax, offset: Int, path: URL, arguments: [String]) -> Bool {
        let req = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(ref.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let info = try? req.sendIfNotDisabled(), path.matchesSourceKitFilePath(info["key.filepath"] as? String),
              let selected = info["key.offset"] as? Int64 else { return false }
        return selected == offset
    }
}
