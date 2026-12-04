import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct NetworkArchiveClassListRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "network_archive_class_list",
        name: "Network Archive Class List",
        description: "Restrict the allowed classes for an HTTPS archive to the concrete classes its format needs",
        rationale: """
            Foundation permits secure-coding subclasses of each allowed class. Listing NSObject therefore
            admits unrelated classes throughout the decoded graph. This analyzer identifies a literal class
            list on NSKeyedUnarchiver and bytes read from a literal HTTPS endpoint with Data or URLSession.
            Select the classes for the expected format and test existing archives before migrating callers.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func field(_ archived: Data) throws -> Any? {
                try NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSString.self], from: archived)
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func field() async throws -> Any? {
                let url = URL(string: "https://example.invalid/field")!
                let (data, _) = try await URLSession.shared.data(from: url)
                return try NSKeyedUnarchiver.unarchivedObject(ofClasses: [↓NSObject.self], from: data)
            }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.decoders.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let sources = ArchiveSources(path: path, arguments: compilerArguments, constants: visitor.constants,
                                     downloadedTuples: visitor.downloadedTuples)
        return visitor.decoders.compactMap { decoder in
            guard sources.symbol(decoder.method)?.components ==
                ["Foundation", "NSKeyedUnarchiver", "unarchivedObject(ofClasses:from:)"],
                sources.isHTTPSData(decoder.bytes),
                let root = decoder.rootClasses.first(where: { token in
                    sources.symbol(token)?.preciseIdentifier == "c:objc(cs)NSObject"
                }) else { return nil }
            let location = Location(file: file, position: root.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var downloadedTuples = [Int: FunctionCallExprSyntax]()
        var decoders = [ArchiveDecoder]()

        override func visitPost(_ node: OptionalBindingConditionSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
            guard node.bindingSpecifier.text == "let", node.attributes.isEmpty else { return }
            for binding in node.bindings {
                guard let tuple = binding.pattern.as(TuplePatternSyntax.self), tuple.elements.count == 2,
                      let name = tuple.elements.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                      let value = binding.initializer?.value, let call = value.archiveCall
                else { continue }
                downloadedTuples[name.positionAfterSkippingLeadingTrivia.utf8Offset] = call
            }
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let decoder = ArchiveDecoder(node) { decoders.append(decoder) }
        }
    }
}

private struct ArchiveDecoder {
    let method: TokenSyntax
    let bytes: ExprSyntax
    let rootClasses: [TokenSyntax]

    init?(_ call: FunctionCallExprSyntax) {
        guard let method = call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
              method.text == "unarchivedObject", call.arguments.map({ $0.label?.text }) == ["ofClasses", "from"],
              let list = call.arguments.first?.expression.as(ArrayExprSyntax.self),
              let bytes = call.arguments.last?.expression else { return nil }
        rootClasses = list.elements.compactMap { element in
            guard let meta = element.expression.as(MemberAccessExprSyntax.self), meta.declName.baseName.text == "self",
                  let name = meta.base?.lastToken(viewMode: .sourceAccurate), name.text == "NSObject"
            else { return nil }
            return name
        }
        guard rootClasses.isNotEmpty else { return nil }
        self.method = method
        self.bytes = bytes
    }
}

private struct ArchiveSources {
    let path: URL
    let arguments: [String]
    let constants: FileLocalConstants
    let downloadedTuples: [Int: FunctionCallExprSyntax]

    func symbol(_ token: TokenSyntax) -> ResolvedSymbolPath? {
        ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments, requiringSystem: true)
    }

    func isHTTPSData(_ bytes: ExprSyntax) -> Bool {
        var current = bytes
        var visited = Set<Int>()
        while let reference = current.as(DeclReferenceExprSyntax.self)?.baseName {
            if let binding = constants.initializer(for: reference, in: path, arguments: arguments) {
                guard visited.insert(binding.offset).inserted else { return false }
                current = binding.expression
            } else {
                let info = cursor(reference)
                guard info?["key.filepath"]?.isEqualTo(path.filepath) == true,
                      let offset = info?["key.offset"] as? Int64,
                      let call = downloadedTuples[Int(offset)] else { return false }
                return isSessionDownload(call)
            }
        }
        guard let call = current.archiveCall, let argument = call.arguments.onlyElement,
              argument.label?.text == "contentsOf", isInitializer(call, on: "Data", name: "init(contentsOf:options:)")
        else { return false }
        return isHTTPSURL(argument.expression)
    }

    private func isSessionDownload(_ call: FunctionCallExprSyntax) -> Bool {
        guard let method = call.calledExpression.as(MemberAccessExprSyntax.self),
              let shared = method.base?.as(MemberAccessExprSyntax.self),
              let type = shared.base?.lastToken(viewMode: .sourceAccurate),
              let argument = call.arguments.onlyElement, argument.label?.text == "from",
              symbol(type)?.components == ["Foundation", "URLSession"],
              symbol(shared.declName.baseName)?.components == ["Foundation", "URLSession", "shared"],
              symbol(method.declName.baseName)?.components == ["Foundation", "URLSession", "data(from:delegate:)"]
        else { return false }
        return isHTTPSURL(argument.expression)
    }

    private func isHTTPSURL(_ expression: ExprSyntax) -> Bool {
        var visited = Set<Int>()
        guard let origin = constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
        else { return false }
        let value = origin.as(ForceUnwrapExprSyntax.self)?.expression ?? origin
        guard let call = value.as(FunctionCallExprSyntax.self), let argument = call.arguments.onlyElement,
              argument.label?.text == "string", isInitializer(call, on: "URL", name: "init(string:)"),
              let literal = argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              let url = URLComponents(string: literal), url.scheme?.lowercased() == "https",
              let host = url.host, host.isNotEmpty else { return false }
        return true
    }

    private func isInitializer(_ call: FunctionCallExprSyntax, on type: String, name: String) -> Bool {
        guard let token = call.calledExpression.lastToken(viewMode: .sourceAccurate), let info = cursor(token)
        else { return false }
        let secondary = info["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] ?? []
        return ([info] + secondary).contains { entry in
            guard entry["key.kind"]?.isEqualTo("source.lang.swift.ref.function.constructor") == true,
                  entry["key.is_system"]?.isEqualTo(true) == true, entry["key.name"]?.isEqualTo(name) == true,
                  let module = entry["key.modulename"] as? String,
                  ["Foundation", "FoundationEssentials"].contains(module),
                  let usr = entry["key.usr"] as? String else { return false }
            return ["Foundation", "FoundationEssentials"].contains {
                usr.hasPrefix("s:\($0.utf8.count)\($0)\(type.utf8.count)\(type)V")
            }
        }
    }

    private func cursor(_ token: TokenSyntax) -> [String: any SourceKitRepresentable]? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        return try? request.sendIfNotDisabled()
    }
}

private extension ExprSyntax {
    var archiveCall: FunctionCallExprSyntax? {
        if let attempt = `as`(TryExprSyntax.self) { return attempt.expression.archiveCall }
        if let awaited = `as`(AwaitExprSyntax.self) { return awaited.expression.archiveCall }
        return `as`(FunctionCallExprSyntax.self)
    }
}
