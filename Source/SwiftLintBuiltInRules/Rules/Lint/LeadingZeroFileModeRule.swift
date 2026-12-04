import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct LeadingZeroFileModeRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "leading_zero_file_mode",
        name: "Leading Zero File Mode",
        description: "Check the intended base of a decimal file mode with a leading zero",
        rationale: """
            Swift reads `0755` as decimal 755. Octal `0o755` has the decimal value 493 and grants different
            permissions. Verify the intended mode before editing. This rule checks direct literals in documented
            mode argument positions of module-qualified Darwin and Glibc calls. A matching module import must
            appear in the file. Files that redeclare the module name are skipped to avoid matching project APIs.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "import Darwin\nDarwin.chmod(path, 0o755)",
            "import Darwin\nDarwin.chmod(path, 755)",
            "import Darwin\nDarwin.chmod(path, 0000)",
            "import Darwin\nDarwin.open(path, 0755)",
            "import Darwin\nDarwin.openat(0755, path, flags, 0o600)",
            "import Darwin\nfile.chmod(path, 0755)",
            "import Glibc\nlet code = 0755",
            "import Darwin\nfunc chmod(_ path: String, _ code: Int) {}\nchmod(path, 0755)",
            "import Darwin\nfunc f(Darwin: Files) { Darwin.chmod(path, 0755) }",
        ]),
        triggeringExamples: #examples([
            "import Darwin\nDarwin.chmod(path, ↓0755)",
            "import Glibc\nGlibc.open(path, flags, ↓0644)",
            "import Darwin\nDarwin.umask(↓0022)",
            "import Glibc\nGlibc.fchmodat(fd, path, ↓0_640, flags)",
        ])
    )
}

private extension LeadingZeroFileModeRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private var importedModules: Set<String>?

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                  let module = member.base?.as(DeclReferenceExprSyntax.self)?.baseName.posixModule,
                  let index = modeIndex(of: member.declName.baseName.text, arity: node.arguments.count),
                  node.arguments.allSatisfy({ $0.label == nil }),
                  let literal = node.arguments.dropFirst(index).first?.expression.as(IntegerLiteralExprSyntax.self),
                  literal.isNonzeroLeadingZeroDecimal else { return }
            if importedModules == nil {
                importedModules = availableModules(in: node.root)
            }
            if importedModules?.contains(module) == true {
                violations.append(literal.positionAfterSkippingLeadingTrivia)
            }
        }

        private func modeIndex(of function: String, arity: Int) -> Int? {
            switch (function, arity) {
            case ("umask", 1): 0
            case ("chmod", 2), ("fchmod", 2), ("lchmod", 2), ("mkdir", 2), ("mkfifo", 2),
                 ("creat", 2), ("mknod", 3): 1
            case ("open", 3), ("mkdirat", 3), ("mkfifoat", 3), ("fchmodat", 4), ("mknodat", 4): 2
            case ("openat", 4): 3
            default: nil
            }
        }

        private func availableModules(in root: Syntax) -> Set<String> {
            var imported = Set<String>()
            var shadowed = Set<String>()
            for token in root.tokens(viewMode: .sourceAccurate) {
                guard let module = token.posixModule, let parent = token.parent else { continue }
                if let component = parent.as(ImportPathComponentSyntax.self),
                   let declaration = component.parent?.parent?.as(ImportDeclSyntax.self),
                   declaration.path.first == component {
                    imported.insert(module)
                } else if token.declaresName {
                    shadowed.insert(module)
                }
            }
            return imported.subtracting(shadowed)
        }
    }
}

private extension TokenSyntax {
    var posixModule: String? {
        switch text {
        case "Darwin", "`Darwin`": "Darwin"
        case "Glibc", "`Glibc`": "Glibc"
        default: nil
        }
    }

    var declaresName: Bool {
        guard let parent else { return false }
        if let named = parent.asProtocol((any NamedDeclSyntax).self) {
            return named.name == self
        }
        switch parent.as(SyntaxEnum.self) {
        case .identifierPattern, .closureShorthandParameter, .genericParameter, .enumCaseElement: return true
        case let .functionParameter(parameter): return (parameter.secondName ?? parameter.firstName) == self
        case let .closureParameter(parameter): return (parameter.secondName ?? parameter.firstName) == self
        case let .closureCapture(capture): return capture.name == self
        default: return false
        }
    }
}

private extension IntegerLiteralExprSyntax {
    var isNonzeroLeadingZeroDecimal: Bool {
        let digits = literal.text.filter { $0 != "_" }
        return digits.first == "0" && digits.allSatisfy { ("0"..."9").contains($0) } && digits.contains { $0 != "0" }
    }
}
