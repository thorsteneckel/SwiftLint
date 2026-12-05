import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Recognizes the SwiftNIO requirement behind a handler method or an event-loop task submission.
final class NIOEventLoopContext {
    let path: URL
    let arguments: [String]
    let dedicatedExecutors: Set<String>
    private var handlers = [SyntaxIdentifier: Bool]()

    init(path: URL, arguments: [String], dedicatedExecutors: Set<String>) {
        self.path = path
        self.arguments = arguments
        self.dedicatedExecutors = dedicatedExecutors
    }

    func contains(_ expression: ExprSyntax) -> Bool {
        let start = expression.positionAfterSkippingLeadingTrivia
        var ancestor = expression.parent
        while let node = ancestor {
            if let closure = node.as(ClosureExprSyntax.self), closure.statements.position <= start {
                return submittedToEventLoop(closure)
            }
            if let function = node.as(FunctionDeclSyntax.self) {
                guard let body = function.body, body.position <= start else { return false }
                if let result = handlers[function.id] {
                    return result
                }
                let result = matches(function.name, owner: [
                    "s:7NIOCore14ChannelHandlerP",
                    "s:7NIOCore22_ChannelInboundHandlerP",
                    "s:7NIOCore23_ChannelOutboundHandlerP",
                    "s:7NIOCore23RemovableChannelHandlerP",
                ])
                handlers[function.id] = result
                return result
            }
            if node.is(AccessorDeclSyntax.self) || node.is(InitializerDeclSyntax.self) ||
                node.is(DeinitializerDeclSyntax.self) {
                return false
            }
            ancestor = node.parent
        }
        return false
    }

    private func submittedToEventLoop(_ closure: ClosureExprSyntax) -> Bool {
        let call: FunctionCallExprSyntax
        if let parent = closure.parent?.as(FunctionCallExprSyntax.self), parent.trailingClosure?.id == closure.id {
            call = parent
        } else if let item = closure.parent?.as(LabeledExprSyntax.self), item.label == nil,
                  let parent = item.parent?.parent?.as(FunctionCallExprSyntax.self),
                  parent.arguments.last?.id == item.id {
            call = parent
        } else {
            return false
        }
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              ["execute", "submit", "scheduleTask"].contains(member.declName.baseName.text) else { return false }
        let name = member.declName.baseName
        if !dedicatedExecutors.isEmpty,
           let selected = ResolvedSymbolPath(at: name, in: path, compilerArguments: arguments),
           dedicatedExecutors.contains(selected.components.joined(separator: ".")) {
            return false
        }
        return matches(name, owner: ["s:7NIOCore9EventLoopP"], expectedNames: [
            "execute(_:)",
            "submit(_:)",
            "scheduleTask(deadline:_:)",
            "scheduleTask(in:_:)",
        ])
    }

    private func matches(_ name: TokenSyntax, owner prefixes: [String], expectedNames: Set<String>? = nil) -> Bool {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(), let usr = info["key.usr"] as? String,
              let spelling = info["key.name"] as? String, expectedNames?.contains(spelling) != false
        else { return false }
        let witnesses = info["key.overrides"] as? [[String: any SourceKitRepresentable]] ?? []
        let swiftName = String(name.text.utf8.count) + name.text
        if info["key.modulename"] as? String == "NIOCore",
           prefixes.contains(where: { usr.hasPrefix($0 + swiftName) }) {
            return true
        }
        let identifiers = witnesses.compactMap { $0["key.usr"] as? String }
        return identifiers.contains { identifier in prefixes.contains(where: identifier.hasPrefix) }
    }
}
