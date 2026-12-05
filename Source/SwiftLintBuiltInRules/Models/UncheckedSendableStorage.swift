import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// A final, unchecked Sendable class whose entire stored state consists of directly stored values.
struct UncheckedSendableStorage {
    private let name: TokenSyntax
    private let sendable: TokenSyntax
    private let initializers: [ExprSyntax]
    let writableFields: [TokenSyntax]

    init?(_ node: ClassDeclSyntax) {
        guard node.modifiers.contains(keyword: .final), node.attributes.isEmpty, node.genericParameterClause == nil,
              node.parent?.parent?.parent?.is(SourceFileSyntax.self) == true,
              let inheritance = node.inheritanceClause?.inheritedTypes.onlyElement?.type.as(AttributedTypeSyntax.self),
              let unchecked = inheritance.attributes.onlyElement?.as(AttributeSyntax.self),
              unchecked.attributeName.as(IdentifierTypeSyntax.self)?.name.text == "unchecked",
              let protocolName = inheritance.baseType.as(IdentifierTypeSyntax.self)?.name ??
                  inheritance.baseType.as(MemberTypeSyntax.self)?.name, protocolName.text == "Sendable"
        else { return nil }
        var values = [ExprSyntax]()
        var writable = [TokenSyntax]()
        for member in node.memberBlock.members {
            guard let variable = member.decl.as(VariableDeclSyntax.self), variable.attributes.isEmpty,
                  variable.modifiers.allSatisfy({ ["private", "fileprivate", "internal", "package", "public"]
                          .contains($0.name.text)
                  }) else { return nil }
            for binding in variable.bindings {
                guard binding.accessorBlock == nil, let initial = binding.initializer?.value,
                      let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier else { return nil }
                values.append(initial)
                if variable.bindingSpecifier.tokenKind == .keyword(.var),
                   !variable.modifiers.contains(keyword: .private),
                   !variable.modifiers.contains(keyword: .fileprivate) {
                    writable.append(name)
                }
            }
        }
        guard writable.isNotEmpty else { return nil }
        writableFields = writable
        name = node.name
        sendable = protocolName
        initializers = values
    }

    /// Check real storage access inside a nonisolated Sendable closure using the target's compiler inputs.
    func permitsMutation(
        of writable: TokenSyntax,
        through property: (owner: String?, name: TokenSyntax),
        types: SourceKitExpressionTypes,
        file: SwiftLintFile,
        arguments: [String]
    ) -> Bool {
        guard let path = file.path, sendable.refersToStandardLibrarySymbol(
            named: "Sendable", in: path, compilerArguments: arguments
        ),
              initializers.allSatisfy({ types[$0].map(Self.isValueType) == true }) else { return false }
        let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let scope = property.owner.map { "extension \($0) {" } ?? ""
        let access = (property.owner == nil ? "" : "Self.") + property.name.text
        let function = property.owner == nil ? "func" : "static func"
        let probe = """
            \(scope)
            private nonisolated \(function) _swiftlint\(nonce)() {
                let _: @Sendable () -> Void = {
                    let _swiftlintValue\(nonce): \(name.text)? = \(access)
                    guard let storage = _swiftlintValue\(nonce) else { return }
                    let previous = storage.\(writable.text)
                    storage.\(writable.text) = previous
                }
            }
            \(property.owner == nil ? "" : "}")
            """
        let source = file.contents
        let start = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
        let inputs = arguments.filter { $0 != "-suppress-warnings" } + ["-strict-concurrency=complete"]
        return path.withTypeCheckedBuffer(contents: source + "\n" + probe, compilerArguments: inputs) { file, inputs in
            file.hasNoProbeWarnings(after: start, arguments: inputs)
        }
    }

    private static func isValueType(_ type: String) -> Bool {
        let scalars: Set<String> = [
            "Swift.Bool",
            "Swift.Int",
            "Swift.Int8",
            "Swift.Int16",
            "Swift.Int32",
            "Swift.Int64",
            "Swift.UInt",
            "Swift.UInt8",
            "Swift.UInt16",
            "Swift.UInt32",
            "Swift.UInt64",
            "Swift.Float",
            "Swift.Double",
            "Swift.String",
        ]
        if scalars.contains(type) {
            return true
        }
        guard type.hasSuffix(">") else { return false }
        for outer in ["Swift.Array<", "Swift.Set<", "Swift.Dictionary<"] where type.hasPrefix(outer) {
            let arguments = type.dropFirst(outer.count).dropLast().split(separator: ",")
            return arguments.allSatisfy { scalars.contains($0.trimmingCharacters(in: .whitespaces)) }
        }
        return false
    }
}

private extension URL {
    func hasNoProbeWarnings(after line: Int, arguments: [String]) -> Bool {
        let request = Request.customRequest(request: [
            "key.request": UID("source.request.diagnostics"),
            "key.name": filepath,
            "key.sourcefile": filepath,
            "key.compilerargs": arguments,
        ])
        guard let info = try? request.sendIfNotDisabled(),
              let entries = info["key.diagnostics"] as? [[String: any SourceKitRepresentable]] else { return false }
        return !entries.contains { entry in
            guard entry["key.severity"]?.isEqualTo("source.diagnostic.severity.warning") == true else { return false }
            return (entry["key.line"] as? Int64).map { $0 > line } ?? true
        }
    }
}
