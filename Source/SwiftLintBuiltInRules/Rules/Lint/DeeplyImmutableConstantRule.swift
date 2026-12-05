import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct DeeplyImmutableConstantRule: AnalyzerRule {
    var configuration = DeeplyImmutableConstantConfiguration()

    static let description = RuleDescription(
        identifier: "deeply_immutable_constant",
        name: "Deeply Immutable Constant",
        description: "A constant promised to be deeply immutable exposes mutable reference state",
        rationale: """
            A let binding protects the reference. Its public API may still expose a mutable Foundation container or
            writable stored property, including through another public let. In symbols, list only public globals or
            type constants with a deep-immutability contract, such as Defaults.options or MyModule.Defaults.options.
            An empty list selects no API. Actor isolation and internally synchronized services have separate contracts.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            public enum Defaults { nonisolated(unsafe) public static let items = NSMutableArray() }
            """,
            """
            public enum Defaults { public static let numbers = [1, 2, 3] }
            """.asExample(configuration: ["symbols": ["Defaults.numbers"]]),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            public enum Defaults { nonisolated(unsafe) public static let ↓items = NSMutableArray() }
            """.asExample(configuration: ["symbols": ["Defaults.items"]]),
            """
            public final class Settings: @unchecked Sendable { public var limit = 1 }
            public let ↓defaults = Settings()
            """.asExample(configuration: ["symbols": ["defaults"]]),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let symbols = configuration.symbols
        guard symbols.isNotEmpty, let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        let candidates = visitor.constants.filter { candidate in
            symbols.contains(candidate.name) || symbols.contains { $0.hasSuffix("." + candidate.name) }
        }
        guard candidates.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let graph = PublicReferences(path: path, arguments: compilerArguments, classes: visitor.classes)
        return candidates.compactMap { candidate in
            let token = candidate.property.name
            guard let declaration = graph.symbol(token), let module = declaration.moduleName,
                  symbols.contains(candidate.name) || symbols.contains(module + "." + candidate.name),
                  graph.exposesMutation(candidate.property) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: token.positionAfterSkippingLeadingTrivia))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var constants = [(name: String, property: StoredReference)]()
        var classes = [Int: ClassDeclSyntax]()

        override func visitPost(_ node: ClassDeclSyntax) {
            guard node.attributes.isEmpty, node.modifiers.contains(keyword: .final),
                  node.modifiers.contains(keyword: .public),
                  node.parent?.parent?.parent?.is(SourceFileSyntax.self) == true
            else { return }
            classes[node.name.positionAfterSkippingLeadingTrivia.utf8Offset] = node
        }

        override func visitPost(_ node: VariableDeclSyntax) {
            guard let property = StoredReference(node) else { return }
            if node.parent?.parent?.parent?.is(SourceFileSyntax.self) == true {
                constants.append((property.name.text, property))
            } else if node.modifiers.contains(keyword: .static), let holder = node.parent?.parent?.parent?.parent,
                      holder.parent?.parent?.parent?.is(SourceFileSyntax.self) == true,
                      !holder.is(ActorDeclSyntax.self),
                      let group = holder.asProtocol((any DeclGroupSyntax).self), group.attributes.isEmpty,
                      group.modifiers.contains(keyword: .public),
                      let type = holder.asProtocol((any NamedDeclSyntax).self) {
                constants.append((type.name.text + "." + property.name.text, property))
            }
        }
    }
}

private struct StoredReference {
    let name: TokenSyntax
    let type: TokenSyntax

    init?(_ variable: VariableDeclSyntax) {
        guard variable.bindingSpecifier.text == "let", variable.attributes.isEmpty,
              variable.modifiers.contains(keyword: .public), let binding = variable.bindings.onlyElement,
              binding.accessorBlock == nil, let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let call = binding.initializer?.value.as(FunctionCallExprSyntax.self),
              let type = call.calledExpression.lastToken(viewMode: .sourceAccurate), type.text != "init"
        else { return nil }
        self.name = name
        self.type = type
    }
}

private struct PublicReferences {
    let path: URL
    let arguments: [String]
    let classes: [Int: ClassDeclSyntax]

    func exposesMutation(_ root: StoredReference) -> Bool {
        var pending = [root]
        var visited = Set<String>()
        while let property = pending.popLast() {
            guard let reference = symbol(property.type), reference.kind == "source.lang.swift.ref.class",
                  let usr = reference.value["key.usr"] as? String,
                  let declaration = symbol(property.name), declaration.hasUnisolatedClassType(reference),
                  visited.insert(usr).inserted else { continue }
            if reference.value["key.is_system"]?.isEqualTo(true) == true {
                if let name = reference.name, Self.mutableFoundationClasses.contains(name),
                   reference.moduleName?.components(separatedBy: ".").first == "Foundation" {
                    return true
                }
                continue
            }
            guard let offset = reference.value["key.offset"] as? Int64,
                  let source = reference.value["key.filepath"] as? String,
                  source == path.filepath ||
                    URL(fileURLWithPath: source).resolvingSymlinksInPath() == path.resolvingSymlinksInPath(),
                  let node = classes[Int(offset)], symbol(node.name)?.hasUnisolatedDeclaration == true else { continue }
            for member in node.memberBlock.members {
                guard let variable = member.decl.as(VariableDeclSyntax.self), variable.attributes.isEmpty,
                      !variable.modifiers.contains(keyword: .static), !variable.modifiers.contains(keyword: .class),
                      variable.modifiers.contains(keyword: .public) else { continue }
                if publiclyWritable(variable) {
                    return true
                }
                if let nested = StoredReference(variable) {
                    pending.append(nested)
                }
            }
        }
        return false
    }

    private func publiclyWritable(_ variable: VariableDeclSyntax) -> Bool {
        guard variable.bindingSpecifier.text == "var", variable.modifiers.allSatisfy({ $0.detail == nil })
        else { return false }
        return variable.bindings.contains {
            guard $0.accessorBlock == nil, let name = $0.pattern.as(IdentifierPatternSyntax.self)?.identifier
            else { return false }
            return symbol(name)?.hasUnisolatedDeclaration == true
        }
    }

    func symbol(_ token: TokenSyntax) -> SourceKittenDictionary? {
        let offset = ByteCount(token.positionAfterSkippingLeadingTrivia.utf8Offset)
        let request = Request.cursorInfoWithoutSymbolGraph(file: path.filepath, offset: offset, arguments: arguments)
        return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
    }

    private static let mutableFoundationClasses: Set<String> = [
        "NSMutableArray",
        "NSMutableDictionary",
        "NSMutableSet",
        "NSMutableOrderedSet",
        "NSMutableString",
        "NSMutableData",
        "NSMutableIndexSet",
        "NSMutableCharacterSet",
    ]
}

private extension SourceKittenDictionary {
    var hasUnisolatedDeclaration: Bool {
        guard let xml = value["key.fully_annotated_decl"] as? String, let name = xml.range(of: "<decl.name>") else {
            return false
        }
        // Inferred global actors are rendered by the compiler even when the source has no attribute.
        return !xml[..<name.lowerBound].contains("<syntaxtype.attribute.name>@")
    }

    func hasUnisolatedClassType(_ reference: SourceKittenDictionary) -> Bool {
        guard hasUnisolatedDeclaration, let type = typeName, let name = reference.name,
              type == name || type.hasSuffix("." + name), let usr = reference.value["key.usr"] as? String,
              let xml = value["key.fully_annotated_decl"] as? String,
              let begin = xml.range(of: "<decl.var.type>"), let end = xml.range(of: "</decl.var.type>"),
              begin.upperBound < end.lowerBound else { return false }
        return xml[begin.upperBound..<end.lowerBound].contains("<ref.class usr=\"\(usr)\"")
    }
}
