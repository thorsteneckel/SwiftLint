import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct ExternalPublicExtensionRule: AnalyzerRule {
    var configuration = ExternalPublicExtensionConfiguration()

    static let description = RuleDescription(
        identifier: "external_public_extension",
        name: "External Public Extension",
        description: "Review public API added to types owned by another module",
        rationale: """
            Public additions to imported types may conflict with APIs added by their owners or other libraries.
            Set `allowed_modules` to exempt the current integration module and `allowed_owner_modules` to exempt
            owners whose types are intentionally extended. The analyzer uses compiler information to establish
            a type's public visibility and foreign ownership. Simple aliases are checked when SourceKit provides
            an unambiguous canonical declaration. Alias chains and specialized generic aliases require manual
            review when ownership cannot be resolved. The compiler handles retroactive conformances, including
            `@retroactive` acknowledgements. Public members remain subject to review.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "extension String { private func helper() {} }",
            "struct Local {}\nextension Local { public func helper() {} }",
            "extension String: @retroactive Error {}",
        ]),
        triggeringExamples: #examples([
            "extension String { ↓public func helper() {} }",
            "public extension String { ↓func helper() {} }",
            "extension Array where Element == Int { ↓public func helper() {} }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, !compilerArguments.isEmpty else { return [] }
        let moduleIndex = compilerArguments.firstIndex(of: "-module-name").map { $0 + 1 }
        let currentModule = moduleIndex.flatMap { compilerArguments.indices.contains($0) ? compilerArguments[$0] : nil }
        guard currentModule.map({ !configuration.allowedModules.contains($0) }) ?? true else { return [] }
        func cursorInfo(_ position: AbsolutePosition) -> [String: any SourceKitRepresentable]? {
            let request = Request.customRequest(request: [
                "key.request": UID("source.request.cursorinfo"),
                "key.sourcefile": path.filepath,
                "key.offset": Int64(ByteCount(position).value),
                "key.compilerargs": compilerArguments,
                "key.retrieve_symbol_graph": 1,
            ])
            return try? request.sendIfNotDisabled()
        }
        let visitor = ExtensionVisitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        return visitor.candidates.flatMap { candidate -> [StyleViolation] in
            guard let info = cursorInfo(candidate.typePosition),
                  let owner = Self.publicTypeOwner(info),
                  !configuration.allowedOwnerModules.contains(owner), owner != currentModule,
                  currentModule != nil || owner == "Swift" else { return [] }
            return candidate.members.compactMap { member in
                guard let info = cursorInfo(member.symbolPosition), Self.isPublicSymbol(info) else { return nil }
                return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                      location: Location(file: file, position: member.position))
            }
        }
    }

    private static func publicTypeOwner(_ info: [String: any SourceKitRepresentable]) -> String? {
        guard let kind = info["key.kind"] as? String else { return nil }
        if kind == "source.lang.swift.ref.typealias" {
            guard let typeUSR = info["key.typeusr"] as? String, typeUSR.hasPrefix("$s"), typeUSR.hasSuffix("mD"),
                  let references = info["key.referenced_symbols"] as? [any SourceKitRepresentable] else { return nil }
            let canonicalUSR = "s:" + typeUSR.dropFirst(2).dropLast(2)
            let matches = references.compactMap { $0 as? [String: any SourceKitRepresentable] }.filter {
                ($0["key.usr"] as? String) == canonicalUSR
            }
            guard matches.count == 1, let match = matches.first,
                  ["public", "open"].contains(match["key.accessibility"] as? String ?? ""),
                  let isSPI = match["key.is_spi"], isSPI.isEqualTo(false) else { return nil }
            return match["key.modulename"] as? String
        }
        guard [
            "source.lang.swift.ref.struct",
            "source.lang.swift.ref.class",
            "source.lang.swift.ref.enum",
            "source.lang.swift.ref.protocol",
        ].contains(kind), isPublicSymbol(info) else { return nil }
        return info["key.modulename"] as? String
    }

    private static func isPublicSymbol(_ info: [String: any SourceKitRepresentable]) -> Bool {
        guard let usr = info["key.usr"] as? String,
              let graph = info["key.symbol_graph"] as? String, let data = graph.data(using: .utf8),
              let document = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let symbols = document["symbols"] as? [[String: Any]],
              let symbol = symbols.first(where: { ($0["identifier"] as? [String: Any])?["precise"] as? String == usr })
        else { return false }
        return ["public", "open"].contains(symbol["accessLevel"] as? String ?? "") &&
            (symbol["spi"] as? Bool) != true
    }
}

private final class ExtensionVisitor: SyntaxVisitor {
    struct Candidate {
        let typePosition: AbsolutePosition
        let members: [Member]
    }

    struct Member {
        let position: AbsolutePosition
        let symbolPosition: AbsolutePosition
    }

    var candidates: [Candidate] = []

    override func visitPost(_ node: ExtensionDeclSyntax) {
        guard !node.attributes.contains(where: {
            $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "_spi"
        }) else { return }
        let typePosition: AbsolutePosition
        if let identifier = node.extendedType.as(IdentifierTypeSyntax.self) {
            typePosition = identifier.name.positionAfterSkippingLeadingTrivia
        } else if let member = node.extendedType.as(MemberTypeSyntax.self) {
            typePosition = member.name.positionAfterSkippingLeadingTrivia
        } else {
            return
        }
        let extensionAccess = node.modifiers.accessLevelModifier?.name.tokenKind
        guard extensionAccess == nil || extensionAccess == .keyword(.public) else { return }
        let members = declarations(in: node.memberBlock.members).compactMap { decl -> Member? in
            guard let modifiers = decl.asProtocol((any WithModifiersSyntax).self)?.modifiers else { return nil }
            let access = modifiers.accessLevelModifier(setter: false)?.name.tokenKind
            guard access == .keyword(.public) || access == .keyword(.open) ||
                    (access == nil && extensionAccess == .keyword(.public)) else { return nil }
            let token = declarationToken(decl)
            guard let token else { return nil }
            return Member(position: decl.positionAfterSkippingLeadingTrivia,
                          symbolPosition: token.positionAfterSkippingLeadingTrivia)
        }
        if !members.isEmpty {
            candidates.append(Candidate(typePosition: typePosition, members: members))
        }
    }

    private func declarationToken(_ decl: DeclSyntax) -> TokenSyntax? {
        let token: TokenSyntax?
        if let named = decl.asProtocol((any NamedDeclSyntax).self) {
            token = named.name
        } else if let variable = decl.as(VariableDeclSyntax.self),
                  variable.bindings.count == 1 {
            token = variable.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier
        } else if let initializer = decl.as(InitializerDeclSyntax.self) {
            token = initializer.initKeyword
        } else if let subscriptDecl = decl.as(SubscriptDeclSyntax.self) {
            token = subscriptDecl.subscriptKeyword
        } else {
            token = nil
        }
        return token
    }

    private func declarations(in members: MemberBlockItemListSyntax) -> [DeclSyntax] {
        members.flatMap { member in
            guard let conditional = member.decl.as(IfConfigDeclSyntax.self) else { return [member.decl] }
            return conditional.clauses.flatMap { clause -> [DeclSyntax] in
                guard case let .decls(decls) = clause.elements else { return [] }
                return declarations(in: decls)
            }
        }
    }
}
