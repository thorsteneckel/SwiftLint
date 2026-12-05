import SwiftLintCore
import SwiftSyntax

enum ExternalArchiveUse {
    case call(FunctionCallExprSyntax, MemberAccessExprSyntax)
    case setting(MemberAccessExprSyntax, ExprSyntax)

    typealias Finding = (bytes: ExprSyntax, token: TokenSyntax, reason: String)

    func resolve(in sources: HTTPSDataSources) -> Finding? {
        switch self {
        case let .setting(member, value):
            let field = member.declName.baseName
            var seen = Set<Int>()
            guard sources.symbol(field)?.preciseIdentifier == "c:objc(cs)NSKeyedUnarchiver(py)requiresSecureCoding",
                  let resolved = sources.constants.value(of: value, in: sources.path, arguments: sources.arguments,
                                                         visited: &seen),
                  resolved.as(BooleanLiteralExprSyntax.self)?.literal.tokenKind == .keyword(.false),
                  let reader = reader(member.base, sources: sources) else { return nil }
            return (reader.bytes, field, "Keep secure coding enabled on the reader of these external archive bytes")
        case let .call(call, member):
            let method = member.declName.baseName
            guard let symbol = sources.symbol(method), let input = call.arguments.onlyElement else { return nil }
            let cls = ["Foundation", "NSKeyedUnarchiver"]
            if symbol.components == cls + ["unarchiveTopLevelObjectWithData(_:)"] ||
                symbol.components == cls + ["unarchiveObject(with:)"] {
                return (input.expression, method, "Decode external archive bytes using an explicit allowed class set")
            }
            guard symbol.components == cls + ["decodeObject(forKey:)"],
                  let reader = reader(member.base, sources: sources),
                  reader.legacy, adjacent(reader.creation, to: call) else { return nil }
            return (reader.bytes, method, "Use a secure reader and concrete allowed classes for this external archive")
        }
    }

    private func reader(
        _ base: ExprSyntax?, sources: HTTPSDataSources
    ) -> (bytes: ExprSyntax, creation: FunctionCallExprSyntax, legacy: Bool)? {
        var seen = Set<Int>()
        guard let base, let origin = sources.constants.value(
            of: base, in: sources.path, arguments: sources.arguments, visited: &seen
        ) else { return nil }
        let value = origin.as(TryExprSyntax.self)?.expression ?? origin
        guard let call = value.as(FunctionCallExprSyntax.self), let item = call.arguments.onlyElement,
              let label = item.label, let usr = sources.symbol(label)?.preciseIdentifier else { return nil }
        let legacy = usr == "c:objc(cs)NSKeyedUnarchiver(im)initForReadingWithData:"
        guard legacy || usr == "c:objc(cs)NSKeyedUnarchiver(im)initForReadingFromData:error:" else { return nil }
        return (item.expression, call, legacy)
    }

    private func adjacent(_ creation: FunctionCallExprSyntax, to use: FunctionCallExprSyntax) -> Bool {
        guard let left = item(containing: creation), let right = item(containing: use),
              let list = left.parent?.as(CodeBlockItemListSyntax.self), list.id == right.parent?.id
        else { return false }
        if left.id == right.id {
            return true
        }
        return list.index(of: left).map { list.index(after: $0) } == list.index(of: right)
    }

    private func item(containing node: FunctionCallExprSyntax) -> CodeBlockItemSyntax? {
        var parent = node.parent
        while let current = parent {
            if let item = current.as(CodeBlockItemSyntax.self) {
                return item
            }
            if current.is(ClosureExprSyntax.self) {
                return nil
            }
            parent = current.parent
        }
        return nil
    }
}
