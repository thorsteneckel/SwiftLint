import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// Project-reviewed entry points whose contract fixes the protocol and provides no transport protection.
final class RegisteredCleartextClientHosts: SyntaxVisitor {
    private let hosts: Set<String>
    private let entries: [String: Set<Int>]
    private let calls: FoundationProcessCalls
    private(set) var matches = [FunctionCallExprSyntax]()

    init(hosts: Set<String>, inputs: Set<String>, calls: FoundationProcessCalls) {
        self.hosts = hosts
        entries = Dictionary(grouping: inputs.compactMap(ConfiguredCallInput.init), by: \.usr)
            .mapValues { Set($0.map(\.position)) }
        self.calls = calls
        super.init(viewMode: .sourceAccurate)
    }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        let selected = node.arguments.enumerated().compactMap { offset, item -> Int? in
            guard let raw = calls.string(item.expression), let host = CurlClientTransfer.remoteHost(raw),
                  hosts.contains(host) else { return nil }
            return offset + 1
        }
        guard !selected.isEmpty, let name = node.calledExpression.lastToken(viewMode: .sourceAccurate) else { return }
        let query = Request.cursorInfoWithoutSymbolGraph(
            file: calls.path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia),
            arguments: calls.arguments
        )
        guard let info = try? query.sendIfNotDisabled(), info["key.is_system"]?.isEqualTo(true) != true,
              let module = info["key.modulename"] as? String,
              !["Foundation", "Network", "Darwin", "NIOCore"].contains(module),
              let usr = info["key.usr"] as? String, let kind = info["key.kind"] as? String,
              kind.hasPrefix("source.lang.swift.ref.function."), let positions = entries[usr],
              !positions.isDisjoint(with: selected) else { return }
        matches.append(node)
    }
}
