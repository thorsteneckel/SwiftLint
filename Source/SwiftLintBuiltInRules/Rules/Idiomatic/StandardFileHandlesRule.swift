import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct StandardFileHandlesRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "standard_file_handles",
        name: "Standard File Handles",
        description: "Use Foundation's named standard file handle for immediate input or output",
        rationale: """
            FileHandle exposes standardInput, standardOutput, and standardError. Use the corresponding handle
            when opening a non-owning wrapper around a standard descriptor solely to perform an immediate
            Foundation read or write. The analyzer leaves owning and retained handles, C stdio, POSIX calls,
            and project-specific methods alone. This suggestion assumes the shared standard handle remains open.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "import Foundation\nfunc emit(_ data: Data) { FileHandle.standardError.write(data) }",
            "import Foundation\nfunc emit(_ d: Data) { FileHandle(fileDescriptor: 2, closeOnDealloc: true).write(d) }",
            "import Foundation\nlet retained = FileHandle(fileDescriptor: 1)",
        ]),
        triggeringExamples: #examples([
            "import Foundation\nfunc emit(_ data: Data) { ↓FileHandle(fileDescriptor: 2).write(data) }",
            "import Foundation\nfunc read() throws { _ = try ↓FileHandle(fileDescriptor: 0).readToEnd() }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let finder = ImmediateStreamOperations(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        return finder.candidates.compactMap { candidate in
            func cursor(at token: TokenSyntax) -> [String: any SourceKitRepresentable]? {
                try? Request.cursorInfoWithoutSymbolGraph(
                    file: path.filepath,
                    offset: ByteCount(token.positionAfterSkippingLeadingTrivia),
                    arguments: compilerArguments
                ).sendIfNotDisabled()
            }
            guard let constructor = cursor(at: candidate.callee), candidate.isFileHandleInitializer(constructor),
                  let operation = cursor(at: candidate.operation), isFoundationSymbol(operation),
                  let name = operation["key.name"] as? String, candidate.stream.permits(name) else { return nil }
            if let descriptor = candidate.constant {
                guard let response = cursor(at: descriptor), response["key.is_system"]?.isEqualTo(true) == true,
                      response["key.name"] as? String == descriptor.text else { return nil }
            }
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity,
                location: Location(file: file, position: candidate.position),
                reason: "Use FileHandle.\(candidate.stream.rawValue) for this standard stream"
            )
        }
    }
}

private enum StandardStream: String {
    case standardInput, standardOutput, standardError

    func permits(_ name: String) -> Bool {
        if self == .standardInput {
            return ["availableData", "readToEnd()", "read(upToCount:)", "readDataToEndOfFile()", "readData(ofLength:)"]
                .contains(name)
        }
        return name == "write(_:)" || name == "write(contentsOf:)"
    }

    init?(descriptor: ExprSyntax) {
        if let integer = descriptor.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue {
            switch integer {
            case 0: self = .standardInput
            case 1: self = .standardOutput
            case 2: self = .standardError
            default: return nil
            }
        } else {
            guard descriptor.is(DeclReferenceExprSyntax.self) || descriptor.is(MemberAccessExprSyntax.self) else {
                return nil
            }
            switch descriptor.lastToken(viewMode: .sourceAccurate)?.text {
            case "STDIN_FILENO": self = .standardInput
            case "STDOUT_FILENO": self = .standardOutput
            case "STDERR_FILENO": self = .standardError
            default: return nil
            }
        }
    }
}

private struct StreamOperation {
    let stream: StandardStream
    let position: AbsolutePosition
    let callee: TokenSyntax
    let operation: TokenSyntax
    let constant: TokenSyntax?
    let initializerName: String

    func isFileHandleInitializer(_ response: [String: any SourceKitRepresentable]) -> Bool {
        let secondary = response["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] ?? []
        return ([response] + secondary).contains { symbol in
            guard isFoundationSymbol(symbol), symbol["key.name"] as? String == initializerName,
                  let usr = symbol["key.usr"] as? String else { return false }
            return usr.hasPrefix("c:objc(cs)NSFileHandle(im)") || usr.hasPrefix("s:10Foundation10FileHandleC")
        }
    }
}

private func isFoundationSymbol(_ symbol: [String: any SourceKitRepresentable]) -> Bool {
    guard symbol["key.is_system"]?.isEqualTo(true) == true, let module = symbol["key.modulename"] as? String else {
        return false
    }
    return module == "Foundation" || module.hasPrefix("Foundation.")
}

private final class ImmediateStreamOperations: SyntaxVisitor {
    var candidates = [StreamOperation]()

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        let arguments = Array(node.arguments)
        guard (1...2).contains(arguments.count), arguments[0].label?.text == "fileDescriptor",
              let stream = StandardStream(descriptor: arguments[0].expression),
              let callee = node.calledExpression.lastToken(viewMode: .sourceAccurate),
              ["FileHandle", "init"].contains(callee.text),
              let member = node.parent?.as(MemberAccessExprSyntax.self),
              let operation = synchronousOperation(member) else { return .visitChildren }
        if arguments.count == 2, arguments[1].label?.text != "closeOnDealloc" ||
            arguments[1].expression.as(BooleanLiteralExprSyntax.self)?.literal.text != "false" {
            return .visitChildren
        }
        let descriptor = arguments[0].expression
        let token = descriptor.lastToken(viewMode: .sourceAccurate)
        let constant = descriptor.is(IntegerLiteralExprSyntax.self) ? nil : token
        let initializer = arguments.count == 1 ? "init(fileDescriptor:)" : "init(fileDescriptor:closeOnDealloc:)"
        candidates.append(StreamOperation(
            stream: stream, position: node.positionAfterSkippingLeadingTrivia, callee: callee, operation: operation,
            constant: constant, initializerName: initializer
        ))
        return .visitChildren
    }

    private func synchronousOperation(_ member: MemberAccessExprSyntax) -> TokenSyntax? {
        let name = member.declName.baseName
        switch name.text {
        case "availableData":
            return name
        case "readToEnd", "read", "readDataToEndOfFile", "readData", "write":
            return member.parent?.as(FunctionCallExprSyntax.self)?.calledExpression.id == member.id ? name : nil
        default:
            return nil
        }
    }
}
