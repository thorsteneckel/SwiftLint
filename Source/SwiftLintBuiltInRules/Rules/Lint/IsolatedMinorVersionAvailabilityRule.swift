import Foundation
import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

struct IsolatedMinorVersionAvailabilityRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "isolated_minor_version_availability",
        name: "Isolated Minor Version Availability",
        description: "Use the full platform version to guard an API introduced in this minor release",
        rationale: """
            A minor version starts over when the operating system moves to a new major release. Checking only
            minorVersion can skip APIs that remain available. The analyzer follows the current ProcessInfo version
            and checks the guarded declaration's introduction on the compiler target using its symbol graph.
            Version displays and functions with an explicit major-version or availability constraint are skipped.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func showVersion() { print(ProcessInfo.processInfo.operatingSystemVersion.minorVersion) }
            """,
            """
            import Foundation
            @available(macOS 10.8, *) func useFeature() {}
            func inspect(_ version: OperatingSystemVersion) {
                if version.minorVersion >= 8 { useFeature() }
            }
            """,
            """
            import Foundation
            func report() {
                let v = ProcessInfo.processInfo.operatingSystemVersion
                if v.minorVersion >= 8 { print(v.minorVersion) }
            }
            """,
            """
            import Foundation
            @available(macOS 10.8, *) func useFeature() {}
            func run() {
                let v = ProcessInfo.processInfo.operatingSystemVersion
                if v.majorVersion == 10, v.minorVersion >= 8 { useFeature() }
            }
            """,
        ]),
        triggeringExamples: triggeringExamples,
        requiresFileOnDisk: true
    )

    private static var triggeringExamples: [Example] {
#if os(macOS)
        #examples([
            """
            import Foundation
            @available(macOS 10.8, *) func useFeature() {}
            func run() {
                let v = ProcessInfo.processInfo.operatingSystemVersion
                if v.↓minorVersion >= 8 { useFeature() }
            }
            """,
            """
            import Foundation
            func moveToTrash(_ url: URL) throws {
                let version = Foundation.ProcessInfo.processInfo.operatingSystemVersion
                if 8 <= version.↓minorVersion {
                    try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                }
            }
            """,
            """
            import Foundation
            @available(macOS 10.8, *) func useFeature() {}
            func run() {
                guard ProcessInfo.processInfo.operatingSystemVersion.↓minorVersion > 7 else { return }
                useFeature()
            }
            """,
        ])
#else
        []
#endif
    }

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let candidates = Visitor(viewMode: .sourceAccurate).walk(tree: tree, handler: \.candidates)
        return candidates.compactMap { candidate in
            guard candidate.version.isCurrentMinorVersion(in: path, arguments: compilerArguments),
                  candidate.operation.refersToStandardLibrarySymbol(named: candidate.operation.text + "(_:_:)",
                                                                    in: path, compilerArguments: compilerArguments)
            else { return nil }
            for feature in candidate.features {
                guard let symbol = ResolvedSymbolPath(at: feature, in: path, compilerArguments: compilerArguments),
                      let introduction = symbol.introduction,
                      introduction.minor == candidate.threshold else { continue }
                let position = candidate.version.minor.positionAfterSkippingLeadingTrivia
                return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                      location: Location(file: file, position: position),
                                      reason: "Use a full availability check for '\(feature.text)', introduced in " +
                                          "\(introduction.platform) \(introduction.version)")
            }
            return nil
        }
    }

    private struct VersionAccess {
        let minor: TokenSyntax
        let operatingSystem: TokenSyntax
        let singleton: TokenSyntax
        let typeName: TokenSyntax

        init?(_ expression: ExprSyntax) {
            guard let member = expression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "minorVersion",
                  let source = member.base?.initializedVersion?.as(MemberAccessExprSyntax.self),
                  source.declName.baseName.text == "operatingSystemVersion",
                  let current = source.base?.as(MemberAccessExprSyntax.self),
                  current.declName.baseName.text == "processInfo", let base = current.base,
                  let typeName = base.as(DeclReferenceExprSyntax.self)?.baseName ??
                      base.as(MemberAccessExprSyntax.self)?.declName.baseName else { return nil }
            self.typeName = typeName
            minor = member.declName.baseName
            operatingSystem = source.declName.baseName
            singleton = current.declName.baseName
        }

        func isCurrentMinorVersion(in file: URL, arguments: [String]) -> Bool {
            let paths = [
                (minor, ["OperatingSystemVersion", "minorVersion"]),
                (operatingSystem, ["ProcessInfo", "operatingSystemVersion"]),
                (singleton, ["ProcessInfo", "processInfo"]),
                (typeName, ["ProcessInfo"]),
            ]
            return paths.allSatisfy { token, path in
                ResolvedSymbolPath(at: token, in: file, compilerArguments: arguments, requiringSystem: true)?
                    .components == ["Foundation"] + path
            }
        }
    }

    private struct Candidate {
        let version: VersionAccess
        let operation: TokenSyntax
        let threshold: Int
        let features: [TokenSyntax]
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: IfExprSyntax) {
            let alternate = node.elseBody?.as(CodeBlockSyntax.self)?.statements
            check(node.conditions, then: node.body.statements.compactMap(\.feature),
                  otherwise: alternate?.compactMap(\.feature) ?? [])
        }

        override func visitPost(_ node: GuardStmtSyntax) {
            guard let item = node.parent?.as(CodeBlockItemSyntax.self),
                  let list = item.parent?.as(CodeBlockItemListSyntax.self),
                  let index = list.index(of: item) else { return }
            let next = list.index(after: index)
            let following = list[next...].prefix(1).compactMap(\.feature)
            check(node.conditions, then: following, otherwise: node.body.statements.compactMap(\.feature))
        }

        private func check(
            _ conditions: ConditionElementListSyntax, then newer: [TokenSyntax], otherwise older: [TokenSyntax]
        ) {
            guard !conditions.hasError, let element = conditions.onlyElement,
                  let expression = element.condition.as(InfixOperatorExprSyntax.self),
                  let token = expression.operator.as(BinaryOperatorExprSyntax.self)?.operator else { return }
            var operation = token.text
            let version: VersionAccess?
            let number: Int?
            if let access = VersionAccess(expression.leftOperand) {
                version = access
                number = expression.rightOperand.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue
            } else {
                version = VersionAccess(expression.rightOperand)
                number = expression.leftOperand.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue
                operation = [">=": "<=", ">": "<", "<=": ">=", "<": ">"][operation] ?? operation
            }
            guard let version, let number else { return }
            let features: [TokenSyntax]
            let threshold: Int
            switch operation {
            case ">=", "==": (features, threshold) = (newer, number)
            case "<", "!=": (features, threshold) = (older, number)
            case ">" where number < Int.max: (features, threshold) = (newer, number + 1)
            case "<=" where number < Int.max: (features, threshold) = (older, number + 1)
            default: return
            }
            guard features.isNotEmpty, let function = conditions.directFunction,
                  !function.hasExplicitVersionConstraint else { return }
            candidates.append(Candidate(version: version, operation: token, threshold: threshold, features: features))
        }
    }
}

private extension ExprSyntax {
    var initializedVersion: ExprSyntax? {
        guard let name = `as`(DeclReferenceExprSyntax.self)?.baseName else { return self }
        guard let identifier = Identifier(name) else { return nil }
        for result in lookup(identifier) {
            switch result {
            case let .fromScope(_, names):
                guard let pattern = names.first?.syntax.as(IdentifierPatternSyntax.self),
                      let binding = pattern.parent?.as(PatternBindingSyntax.self),
                      binding.accessorBlock == nil, let variable = binding.parent?.parent?.as(VariableDeclSyntax.self),
                      variable.bindingSpecifier.tokenKind == .keyword(.let), variable.attributes.isEmpty,
                      variable.modifiers.isEmpty, variable.parent?.is(CodeBlockItemSyntax.self) == true
                else { return nil }
                return binding.initializer?.value
            case .lookForImplicitClosureParameters: continue
            default: return nil
            }
        }
        return nil
    }

    var featureName: TokenSyntax? {
        if let attempt = `as`(TryExprSyntax.self) {
            return attempt.expression.featureName
        }
        if let suspension = `as`(AwaitExprSyntax.self) {
            return suspension.expression.featureName
        }
        if let call = `as`(FunctionCallExprSyntax.self) {
            return call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName
        }
        return `as`(MemberAccessExprSyntax.self)?.declName.baseName
    }
}

private extension CodeBlockItemSyntax {
    var feature: TokenSyntax? {
        if let expression = item.as(ExprSyntax.self) {
            return expression.featureName
        }
        if let returned = item.as(ReturnStmtSyntax.self) {
            return returned.expression?.featureName
        }
        return item.as(VariableDeclSyntax.self)?.bindings.onlyElement?.initializer?.value.featureName
    }
}

private extension ConditionElementListSyntax {
    var directFunction: FunctionDeclSyntax? {
        var node = parent
        while let ancestor = node, !ancestor.is(CodeBlockSyntax.self) {
            node = ancestor.parent
        }
        return node?.parent?.as(FunctionDeclSyntax.self)
    }
}

private extension FunctionDeclSyntax {
    var hasExplicitVersionConstraint: Bool {
        if tokens(viewMode: .sourceAccurate).contains(where: {
            ["majorVersion", "isOperatingSystemAtLeast", "#available", "#unavailable"].contains($0.text)
        }) {
            return true
        }
        var ancestor: Syntax? = Syntax(self)
        while let node = ancestor {
            if node.asProtocol((any WithAttributesSyntax).self)?.attributes.contains(where: {
                $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "available"
            }) == true {
                return true
            }
            ancestor = node.parent
        }
        return false
    }
}
