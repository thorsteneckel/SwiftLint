import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct ExcessiveFilePermissionsRule: AnalyzerRule {
    var configuration = ExcessiveFilePermissionsConfiguration()

    static let description = RuleDescription(
        identifier: "excessive_file_permissions",
        name: "Excessive File Permissions",
        description: "Review the requested POSIX permissions against this project's access policy",
        rationale: """
            File creation, directory creation and permission changes can have different access policies.
            The three forbidden-bit masks default to `"0o002"`, which checks writes by other users.
            For example, set `file_forbidden_bits` to `"0o077"` for owner-only files while retaining an
            appropriate group policy for directories. Set a mask to `"0o000"` to disable that check.
            For chmod or setAttributes the item type is generally unknown, so configure
            `existing_item_forbidden_bits` separately. Apply a nested configuration to shared fixtures.

            The rule checks the requested mode. Process umask, inherited ACLs and filesystem policy
            also influence effective access. Review these separately before changing permissions.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func configure(_ path: String) throws {
                try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: path)
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func configure(_ path: String) throws {
                try FileManager.default.setAttributes([.posixPermissions: ↓0o666], ofItemAtPath: path)
            }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let permissions = POSIXPermissionArgument.find(in: tree, at: path, arguments: compilerArguments) {
            $0.is(IntegerLiteralExprSyntax.self) || $0.is(DeclReferenceExprSyntax.self) ||
                $0.is(MemberAccessExprSyntax.self) || $0.is(InfixOperatorExprSyntax.self) || $0.is(TupleExprSyntax.self)
        }
        guard !permissions.isEmpty else { return [] }
        let visitor = ConstantVisitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let resolver = Resolver(path: path, arguments: compilerArguments, constants: visitor.constants)
        return permissions.compactMap { mode in
            guard let forbidden = forbiddenBits(for: mode, resolver: resolver), forbidden != 0,
                  let value = resolver.value(of: mode.expression), (0...0o7777).contains(value),
                  value & forbidden != 0 else { return nil }
            let bits = PermissionMask.octal(value & forbidden)
            let reason = "\(mode.operation) requests \(PermissionMask.octal(value)), including prohibited bits \(bits)"
            let location = Location(file: file, position: mode.expression.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private func forbiddenBits(for mode: POSIXPermissionArgument, resolver: Resolver) -> Int? {
        switch mode.operation {
        case "mkdir", "mkdirat", "createDirectory":
            return configuration.directoryForbiddenBits.bits
        case "createFile", "creat", "mkfifo", "mkfifoat":
            return configuration.fileForbiddenBits.bits
        case "open", "openat":
            guard let call = mode.expression.parent?.parent?.parent?.as(FunctionCallExprSyntax.self),
                  let flags = call.arguments.dropLast().last?.expression, resolver.canCreateFile(flags)
            else { return nil }
            return configuration.fileForbiddenBits.bits
        case "chmod", "fchmod", "fchmodat", "lchmod", "setAttributes":
            return configuration.existingItemForbiddenBits.bits
        default:
            return nil
        }
    }
}

private extension ExcessiveFilePermissionsRule {
    final class ConstantVisitor: SyntaxVisitor {
        var constants = FileLocalConstants()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }
    }

    struct Resolver {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants

        private static let masks = [
            "S_IRUSR": 0o400,
            "S_IWUSR": 0o200,
            "S_IXUSR": 0o100,
            "S_IRWXU": 0o700,
            "S_IRGRP": 0o040,
            "S_IWGRP": 0o020,
            "S_IXGRP": 0o010,
            "S_IRWXG": 0o070,
            "S_IROTH": 0o004,
            "S_IWOTH": 0o002,
            "S_IXOTH": 0o001,
            "S_IRWXO": 0o007,
            "S_ISUID": 0o4000,
            "S_ISGID": 0o2000,
            "S_ISVTX": 0o1000,
        ]

        func value(of expression: ExprSyntax) -> Int? {
            var remaining = 128
            return evaluate(expression, remaining: &remaining, flags: false)
        }

        func canCreateFile(_ expression: ExprSyntax) -> Bool {
            var remaining = 128
            return evaluate(expression, remaining: &remaining, flags: true) == 1
        }

        /// In flag mode, only the presence of O_CREAT (or O_TMPFILE) through bitwise OR matters.
        private func evaluate(_ expression: ExprSyntax, remaining: inout Int, flags: Bool) -> Int? {
            guard remaining > 0 else { return nil }
            remaining -= 1
            if let integer = expression.as(IntegerLiteralExprSyntax.self) {
                return flags ? nil : integer.representedLiteralValue
            }
            let reference = expression.as(DeclReferenceExprSyntax.self)?.baseName ??
                expression.as(MemberAccessExprSyntax.self)?.declName.baseName
            if let reference {
                let name = reference.text
                let bit: Int?
                if flags {
                    bit = ["O_CREAT", "O_TMPFILE"].contains(name) ? 1 : nil
                } else {
                    bit = Self.masks[name]
                }
                if let bit, let symbol = resolved(reference), symbol.count == 2, symbol[1] == name,
                   ["Darwin", "Glibc", "SwiftGlibc", "Musl", "Android"].contains(symbol[0]) ||
                    symbol[0].hasPrefix("Darwin.") || symbol[0].hasPrefix("_DarwinFoundation") {
                    return bit
                }
                guard expression.is(DeclReferenceExprSyntax.self),
                      let binding = constants.initializer(for: reference, in: path, arguments: arguments)
                else { return nil }
                return evaluate(binding.expression, remaining: &remaining, flags: flags)
            }
            if let tuple = expression.as(TupleExprSyntax.self), let element = tuple.elements.onlyElement,
               element.label == nil, element.trailingComma == nil {
                return evaluate(element.expression, remaining: &remaining, flags: flags)
            }
            guard let binary = expression.as(InfixOperatorExprSyntax.self),
                  let operation = binary.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  operation.text == "|" || (!flags && operation.text == "&"), let symbol = resolved(operation),
                  symbol.count == 3, symbol[0] == "Swift", symbol[2] == operation.text + "(_:_:)",
                  ["Int", "UInt", "Int16", "UInt16", "Int32", "UInt32", "Int64", "UInt64"].contains(symbol[1])
            else { return nil }
            let lhs = evaluate(binary.leftOperand, remaining: &remaining, flags: flags)
            let rhs = evaluate(binary.rightOperand, remaining: &remaining, flags: flags)
            if flags {
                return lhs == 1 || rhs == 1 ? 1 : nil
            }
            guard let lhs, let rhs else { return nil }
            return operation.text == "|" ? lhs | rhs : lhs & rhs
        }

        private func resolved(_ token: TokenSyntax) -> [String]? {
            ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments, requiringSystem: true)?.components
        }
    }
}
