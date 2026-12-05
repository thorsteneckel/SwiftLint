import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct DocumentWindowAlertSheetRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "document_window_alert_sheet",
        name: "Document Window Alert Sheet",
        description: "Present the alert as a sheet on this document window and handle its response in the completion",
        rationale: """
            An app-modal alert interrupts interaction with every document. AppKit provides NSDocument.windowForSheet
            for presenting a sheet attached to the relevant document. This analyzer checks a synchronous IBAction
            that has already unwrapped that window and handles the alert result there. It verifies that the response
            handler compiles as an AppKit sheet completion. An action without a suitable window can use runModal().
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import AppKit
            final class Document: NSDocument {
                @IBAction func confirm(_ sender: Any?) {
                    guard let window = windowForSheet else { return }
                    let alert = NSAlert()
                    alert.beginSheetModal(for: window) { response in
                        if response == .alertFirstButtonReturn { window.title = "Approved" }
                    }
                }
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import AppKit
            final class Document: NSDocument {
                @IBAction func confirm(_ sender: Any?) {
                    guard let window = self.windowForSheet else { return }
                    let alert = NSAlert()
                    alert.messageText = "Continue?"
                    let response = alert.↓runModal()
                    if response == .alertFirstButtonReturn { window.title = "Approved" }
                }
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let finder = Visitor(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        guard finder.actions.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let source = Array(file.contents.utf8)
        return finder.actions.compactMap { action in
            guard action.supportsSheet(in: source, path: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: action.runModal.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var actions = [DocumentAlertAction]()

        override func visitPost(_ node: FunctionDeclSyntax) {
            if let action = DocumentAlertAction(node) {
                actions.append(action)
            }
        }
    }
}

private struct DocumentAlertAction {
    let window: TokenSyntax
    let windowProperty: TokenSyntax
    let alert: TokenSyntax
    let constructor: TokenSyntax
    let response: TokenSyntax
    let runModal: TokenSyntax
    let responseStatement: VariableDeclSyntax
    let handler: ExpressionStmtSyntax

    init?(_ function: FunctionDeclSyntax) {
        let attributes = function.attributes.compactMap {
            $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription
        }
        guard attributes.contains("IBAction"),
              function.signature.effectSpecifiers == nil, function.signature.returnClause == nil,
              let items = function.body?.statements, items.count >= 4,
              let first = items.first?.item.as(GuardStmtSyntax.self),
              let local = first.conditions.onlyElement?.condition.as(OptionalBindingConditionSyntax.self),
              local.bindingSpecifier.tokenKind == .keyword(.let),
              let window = local.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let source = local.initializer?.value, let property = source.documentWindowProperty,
              let exit = first.body.statements.onlyElement?.item.as(ReturnStmtSyntax.self), exit.expression == nil,
              let allocation = items.dropFirst().first?.item.as(VariableDeclSyntax.self)?.alertBinding,
              let constructor = allocation.call.calledExpression.lastToken(viewMode: .sourceAccurate),
              ["NSAlert", "AppKit.NSAlert"].contains(allocation.call.calledExpression.trimmedDescription),
              let statement = items.dropLast().last?.item.as(VariableDeclSyntax.self),
              let result = statement.alertBinding,
              let method = result.call.calledExpression.as(MemberAccessExprSyntax.self),
              method.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == allocation.name.text,
              method.declName.baseName.text == "runModal",
              let handler = items.last?.item.as(ExpressionStmtSyntax.self),
              handler.expression.is(IfExprSyntax.self) || handler.expression.is(SwitchExprSyntax.self),
              items.dropFirst(2).dropLast(2).allSatisfy({ $0.isAlertConfiguration(named: allocation.name.text) })
        else { return nil }
        self.window = window
        windowProperty = property
        alert = allocation.name
        self.constructor = constructor
        response = result.name
        runModal = method.declName.baseName
        responseStatement = statement
        self.handler = handler
    }

    func supportsSheet(in source: [UInt8], path: URL, arguments: [String]) -> Bool {
        guard windowProperty.isAppKitSymbol("c:objc(cs)NSDocument(py)windowForSheet", path: path, arguments: arguments),
              constructor.isAppKitSymbol("c:objc(cs)NSAlert", path: path, arguments: arguments),
              runModal.isAppKitSymbol("c:objc(cs)NSAlert(im)runModal", path: path, arguments: arguments)
        else { return false }
        let tokens = handler.tokens(viewMode: .sourceAccurate)
        guard [window, response].allSatisfy({ name in
            guard let usr = name.alertSymbol(path: path, arguments: arguments)?["key.usr"] as? String
            else { return false }
            return tokens.contains { token in
                token.text == name.text &&
                    token.alertSymbol(path: path, arguments: arguments)?["key.usr"]?.isEqualTo(usr) == true
            }
        }) else { return false }
        let start = responseStatement.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = handler.endPositionBeforeTrailingTrivia.utf8Offset
        let method = "beginSheetModal"
        let prefix = alert.text + "."
        let replacement = prefix + method + "(for: " + window.text + ", completionHandler: { " +
            response.text + " in\n" + handler.trimmedDescription + "\n})"
        var bytes = source
        bytes.replaceSubrange(start..<end, with: replacement.utf8)
        guard let contents = String(bytes: bytes, encoding: .utf8) else { return false }
        return path.withTypeCheckedBuffer(contents: contents, compilerArguments: arguments) { virtual, inputs in
            let token = TokenSyntax.identifier(method).with(\.leadingTrivia, .spaces(start + prefix.utf8.count))
            return token.isAppKitSymbol("c:objc(cs)NSAlert(im)beginSheetModalForWindow:completionHandler:",
                                        path: virtual, arguments: inputs)
        }
    }
}

private extension ExprSyntax {
    var isAlertString: Bool {
        guard let literal = `as`(StringLiteralExprSyntax.self) else { return false }
        return literal.segments.allSatisfy { $0.is(StringSegmentSyntax.self) }
    }

    var documentWindowProperty: TokenSyntax? {
        if let reference = `as`(DeclReferenceExprSyntax.self), reference.baseName.text == "windowForSheet" {
            return reference.baseName
        }
        guard let access = `as`(MemberAccessExprSyntax.self), access.base?.trimmedDescription == "self",
              access.declName.baseName.text == "windowForSheet" else { return nil }
        return access.declName.baseName
    }
}

private extension VariableDeclSyntax {
    var alertBinding: (name: TokenSyntax, call: FunctionCallExprSyntax)? {
        guard bindingSpecifier.tokenKind == .keyword(.let), let binding = bindings.onlyElement,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let call = binding.initializer?.value.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
              call.trailingClosure == nil else { return nil }
        return (name, call)
    }
}

private extension CodeBlockItemSyntax {
    func isAlertConfiguration(named alert: String) -> Bool {
        if let call = item.as(FunctionCallExprSyntax.self),
           let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.base?.trimmedDescription == alert,
           member.declName.baseName.text == "addButton", let arg = call.arguments.onlyElement,
           arg.label?.text == "withTitle", call.trailingClosure == nil {
            return arg.expression.isAlertString
        }
        guard let sequence = item.as(SequenceExprSyntax.self), sequence.elements.count == 3,
              sequence.elements.dropFirst().first?.is(AssignmentExprSyntax.self) == true,
              let access = sequence.elements.first?.as(MemberAccessExprSyntax.self),
              access.base?.trimmedDescription == alert,
              let value = sequence.elements.last else { return false }
        switch access.declName.baseName.text {
        case "messageText", "informativeText":
            return value.isAlertString
        case "alertStyle":
            guard let style = value.as(MemberAccessExprSyntax.self), style.base == nil else { return false }
            return ["informational", "warning", "critical"].contains(style.declName.baseName.text)
        default:
            return false
        }
    }
}

private extension TokenSyntax {
    func isAppKitSymbol(_ usr: String, path: URL, arguments: [String]) -> Bool {
        guard let info = alertSymbol(path: path, arguments: arguments), let module = info["key.modulename"] as? String
        else { return false }
        return (module == "AppKit" || module.hasPrefix("AppKit.")) &&
            info["key.is_system"]?.isEqualTo(true) == true && info["key.usr"]?.isEqualTo(usr) == true
    }

    func alertSymbol(path: URL, arguments: [String]) -> [String: any SourceKitRepresentable]? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset), arguments: arguments
        )
        return try? request.sendIfNotDisabled()
    }
}
