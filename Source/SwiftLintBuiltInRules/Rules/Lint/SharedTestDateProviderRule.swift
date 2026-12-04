import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct SharedTestDateProviderRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "shared_test_date_provider",
        name: "Shared Test Date Provider",
        description: "These parallel tests install different dates in one shared provider across a suspension",
        rationale: """
            Even on the main actor, another test can replace a global date provider while a test is suspended.
            Restoring the provider with defer runs after the suspension and cannot isolate concurrent tests.
            Pass a per-test clock or date provider. This analyzer checks unparameterized Swift Testing tests in the
            same file that install different fixed dates, yield and then read the same stored static provider.
            Suites with scheduling traits and task-local or instance storage are excluded.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            import Testing
            @MainActor enum ClockProvider { static var now: () -> Date = Date.init }
            @Suite(.serialized) struct Dates {
                @Test @MainActor func first() async {
                    ClockProvider.now = { Date(timeIntervalSince1970: 1) }
                    await Task.yield()
                    _ = ClockProvider.now()
                }
                @Test @MainActor func second() async {
                    ClockProvider.now = { Date(timeIntervalSince1970: 2) }
                    await Task.yield()
                    _ = ClockProvider.now()
                }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            import Testing
            @MainActor enum ClockProvider { static var now: () -> Date = Date.init }
            @Test @MainActor func first() async {
                ClockProvider.↓now = { Date(timeIntervalSince1970: 1) }
                defer { ClockProvider.now = Date.init }
                await Task.yield()
                _ = ClockProvider.now()
            }
            @Test @MainActor func second() async {
                ClockProvider.↓now = { Date(timeIntervalSince1970: 2) }
                defer { ClockProvider.now = Date.init }
                await Task.yield()
                _ = ClockProvider.now()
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
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.tests.count >= 2, visitor.providers.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        var verified = [(TestWindow, Int)]()
        var datesByProvider = [Int: Set<Date>]()
        for test in visitor.tests {
            guard let provider = test.provider(
                in: path, arguments: compilerArguments, types: types, defaults: visitor.providers
            ) else { continue }
            verified.append((test, provider))
            datesByProvider[provider, default: []].insert(test.instant)
        }
        return verified.compactMap { window, definition in
            guard let dates = datesByProvider[definition], dates.count > 1 else { return nil }
            let location = Location(file: file, position: window.write.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var providers = [Int: TokenSyntax]()
        var tests = [TestWindow]()

        override func visitPost(_ node: VariableDeclSyntax) {
            guard node.attributes.isEmpty, node.modifiers.contains(keyword: .static),
                  node.bindingSpecifier.text == "var",
                  let binding = node.bindings.onlyElement, binding.accessorBlock == nil,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let value = binding.initializer?.value.as(MemberAccessExprSyntax.self),
                  value.declName.baseName.text == "init" else { return }
            providers[name.positionAfterSkippingLeadingTrivia.utf8Offset] = value.declName.baseName
        }

        override func visitPost(_ node: FunctionDeclSyntax) {
            if let window = TestWindow(node) { tests.append(window) }
        }
    }
}

private struct TestWindow {
    let attributes: [TestAttributes]
    let lhs: MemberAccessExprSyntax
    let date: FunctionCallExprSyntax
    let label: TokenSyntax
    let instant: Date
    let yield: TokenSyntax
    let read: TokenSyntax

    var write: TokenSyntax { lhs.declName.baseName }

    init?(_ test: FunctionDeclSyntax) {
        guard test.signature.effectSpecifiers?.asyncSpecifier != nil, test.signature.parameterClause.parameters.isEmpty,
              let marker = TestAttributes(test.attributes, named: "Test"), marker.macro != nil,
              let body = test.body else { return nil }
        if test.parent?.parent?.parent?.is(SourceFileSyntax.self) == true {
            attributes = [marker]
        } else {
            guard let owner = test.parent?.parent?.parent?.parent?.as(StructDeclSyntax.self),
                  owner.parent?.parent?.parent?.is(SourceFileSyntax.self) == true,
                  let suite = TestAttributes(owner.attributes, named: "Suite") else { return nil }
            attributes = [marker, suite]
        }
        let items = Array(body.statements)
        guard items.count >= 3, let first = items.first?.item.as(InfixOperatorExprSyntax.self),
              first.operator.is(AssignmentExprSyntax.self), let lhs = first.leftOperand.as(MemberAccessExprSyntax.self),
              let closure = first.rightOperand.as(ClosureExprSyntax.self), closure.signature == nil,
              let statement = closure.statements.onlyElement,
              let value = statement.item.as(ReturnStmtSyntax.self)?.expression ?? statement.item.as(ExprSyntax.self),
              let date = value.as(FunctionCallExprSyntax.self), let arg = date.arguments.onlyElement,
              let label = arg.label, label.text == "timeIntervalSince1970", let literal = arg.expression.numericLiteral,
              let seconds = Double(literal.replacingOccurrences(of: "_", with: "")), seconds.isFinite
        else { return nil }
        let rest = items.dropFirst().drop(while: { $0.item.is(DeferStmtSyntax.self) })
        guard let wait = rest.first?.item.as(AwaitExprSyntax.self)?.expression.as(FunctionCallExprSyntax.self),
              wait.arguments.isEmpty, let task = wait.calledExpression.as(MemberAccessExprSyntax.self),
              task.declName.baseName.text == "yield", let observed = rest.dropFirst().first?.dateRead,
              observed.declName.baseName.text == lhs.declName.baseName.text else { return nil }
        self.lhs = lhs
        self.date = date
        self.label = label
        instant = Date(timeIntervalSince1970: seconds)
        yield = task.declName.baseName
        read = observed.declName.baseName
    }

    func provider(
        in path: URL, arguments: [String], types: SourceKitExpressionTypes, defaults: [Int: TokenSyntax]
    ) -> Int? {
        let dates = Set(["Foundation.Date", "FoundationEssentials.Date"])
        guard attributes.allSatisfy({ $0.isStandard(in: path, arguments: arguments) }),
              let type = types[date], dates.contains(type), let signature = types[lhs],
              ["() -> " + type, "@Sendable () -> " + type].contains(signature),
              label.isFoundationDate("init(timeIntervalSince1970:)", in: path, arguments: arguments),
              yield.refersToStandardLibrarySymbol(named: "yield()", in: path, compilerArguments: arguments),
              let field = write.staticField(in: path, arguments: arguments),
              read.staticField(in: path, arguments: arguments) == field, let initial = defaults[field],
              initial.isFoundationDate("init()", in: path, arguments: arguments) else { return nil }
        return field
    }
}

private struct TestAttributes {
    let name: String
    var macro: TokenSyntax?
    var isolation: TokenSyntax?

    init?(_ attributes: AttributeListSyntax, named name: String) {
        self.name = name
        for element in attributes {
            guard let attr = element.as(AttributeSyntax.self), attr.arguments == nil ||
                attr.arguments?.as(LabeledExprListSyntax.self)?.isEmpty == true else { return nil }
            let identifier = attr.attributeName.as(IdentifierTypeSyntax.self)?.name
            let member = attr.attributeName.as(MemberTypeSyntax.self)
            guard let token = identifier ?? member?.name else { return nil }
            if token.text == name, macro == nil {
                // SourceKit reports a qualified attribute macro at the start of its module name.
                macro = attr.attributeName.firstToken(viewMode: .sourceAccurate)
            } else if token.text == "MainActor", isolation == nil {
                isolation = token
            } else {
                return nil
            }
        }
    }

    func isStandard(in path: URL, arguments: [String]) -> Bool {
        macro?.refersToSystemSymbol(named: name + "(_:)", inModules: ["Testing"], in: path,
                                    compilerArguments: arguments) != false &&
            isolation?.refersToStandardLibrarySymbol(named: "MainActor", in: path,
                                                     compilerArguments: arguments) != false
    }
}

private extension CodeBlockItemSyntax {
    var dateRead: MemberAccessExprSyntax? {
        let value: ExprSyntax?
        if let decl = item.as(VariableDeclSyntax.self), decl.attributes.isEmpty, decl.bindingSpecifier.text == "let" {
            value = decl.bindings.onlyElement?.initializer?.value
        } else if let discarded = item.as(InfixOperatorExprSyntax.self),
                  discarded.leftOperand.is(DiscardAssignmentExprSyntax.self),
                  discarded.operator.is(AssignmentExprSyntax.self) {
            value = discarded.rightOperand
        } else {
            value = item.as(ExprSyntax.self)
        }
        guard let call = value?.as(FunctionCallExprSyntax.self), call.arguments.isEmpty else { return nil }
        return call.calledExpression.as(MemberAccessExprSyntax.self)
    }
}

private extension ExprSyntax {
    var numericLiteral: String? {
        `as`(IntegerLiteralExprSyntax.self)?.literal.text ?? `as`(FloatLiteralExprSyntax.self)?.literal.text
    }
}

private extension TokenSyntax {
    func staticField(in file: URL, arguments: [String]) -> Int? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: file.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(),
              info["key.kind"]?.isEqualTo("source.lang.swift.ref.var.static") == true,
              let source = info["key.filepath"] as? String, source == file.filepath ||
                  URL(fileURLWithPath: source).resolvingSymlinksInPath() == file.resolvingSymlinksInPath(),
              let offset = info["key.offset"] as? Int64 else { return nil }
        return Int(offset)
    }

    func isFoundationDate(_ name: String, in file: URL, arguments: [String]) -> Bool {
        refersToSystemSymbol(named: name, inModules: ["Foundation", "FoundationEssentials"], in: file,
                             compilerArguments: arguments)
    }
}
