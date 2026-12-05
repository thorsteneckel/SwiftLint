import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Resolves secret input positions, standard integer draws and the identity of a Security output buffer.
struct SecretRandomnessSymbols {
    let path: URL
    let arguments: [String]
    let constants: FileLocalConstants
    let types: SourceKitExpressionTypes
    let configuration: SecretRandomnessSourceConfiguration

    func secretInputs(of call: FunctionCallExprSyntax, registered: [String: Set<Int>]) -> [ExprSyntax] {
        if let item = call.arguments.onlyElement, let label = item.label, label.text == "data",
           let info = cursor(label), info["key.modulename"] as? String == "CryptoKit",
           info["key.is_system"]?.isEqualTo(true) == true,
           (info["key.usr"] as? String)?.hasPrefix("s:9CryptoKit12SymmetricKeyV4data") == true {
            return [item.expression]
        }
        guard !registered.isEmpty, let name = call.calledExpression.lastToken(viewMode: .sourceAccurate),
              let info = cursor(name), let usr = info["key.usr"] as? String else { return [] }
        let candidates = info["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] ?? []
        let constructors = candidates.filter {
            $0["key.kind"]?.isEqualTo("source.lang.swift.ref.function.constructor") == true
        }
        let selected: String
        if let constructor = constructors.onlyElement?["key.usr"] as? String {
            selected = constructor
        } else {
            guard constructors.isEmpty, let kind = info["key.kind"] as? String,
                  kind.hasPrefix("source.lang.swift.ref.function.") else { return [] }
            selected = usr
        }
        guard let positions = registered[selected] else { return [] }
        return call.arguments.enumerated().compactMap { offset, item in
            positions.contains(offset + 1) ? item.expression : nil
        }
    }

    func findings(in input: ExprSyntax) -> [(AbsolutePosition, String)] {
        var visited = Set<Int>()
        return findings(in: input, visited: &visited)
    }

    private func findings(in input: ExprSyntax, visited: inout Set<Int>) -> [(AbsolutePosition, String)] {
        if let reference = input.as(DeclReferenceExprSyntax.self)?.baseName {
            if let binding = constants.initializer(for: reference, in: path, arguments: arguments) {
                guard visited.insert(binding.offset).inserted else { return [] }
                return findings(in: binding.expression, visited: &visited)
            }
            if SecretRandomBufferStatus(symbols: self).unchecked(at: reference) {
                let reason = "Check SecRandomCopyBytes for success before using this buffer as secret material"
                return [(reference.positionAfterSkippingLeadingTrivia, reason)]
            }
            return []
        }
        if let items = input.as(ArrayExprSyntax.self)?.elements {
            return items.flatMap { findings(in: $0.expression, visited: &visited) }
        }
        guard let call = input.as(FunctionCallExprSyntax.self),
              let name = call.calledExpression.lastToken(viewMode: .sourceAccurate) else { return [] }
        if let generator = generatorType(call, name: name) {
            return generatorFinding(at: call, name: generator)
        }
        guard let item = call.arguments.onlyElement, let info = cursor(name),
              let module = info["key.modulename"] as? String,
              ["Foundation", "FoundationEssentials"].contains(module), info["key.name"] as? String == "Data",
              info["key.is_system"]?.isEqualTo(true) == true else { return [] }
        let constructors = info["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] ?? []
        guard constructors.onlyElement?["key.name"] as? String == "init(_:)", item.label == nil else { return [] }
        return findings(in: item.expression, visited: &visited)
    }

    private func generatorType(_ call: FunctionCallExprSyntax, name: TokenSyntax) -> String? {
        guard name.text == "random" || name.text == "next", let info = cursor(name),
              let usr = info["key.usr"] as? String else { return nil }
        if name.text == "next", call.arguments.isEmpty {
            let requirement = "s:SG4nexts6UInt64VyF"
            let witnesses = info["key.overrides"] as? [[String: any SourceKitRepresentable]] ?? []
            guard usr == requirement || witnesses.contains(where: { $0["key.usr"] as? String == requirement }),
                  let base = call.calledExpression.as(MemberAccessExprSyntax.self)?.base else { return nil }
            return types[base] ?? "unknown"
        }
        guard info["key.modulename"] as? String == "Swift", usr.hasPrefix("s:s17FixedWidthIntegerPsE6random2in")
        else { return nil }
        guard let item = call.arguments.first(where: { $0.label?.text == "using" }) else {
            return "Swift.SystemRandomNumberGenerator"
        }
        guard let argument = item.expression.as(InOutExprSyntax.self) else { return nil }
        return types[argument.expression] ?? "unknown"
    }

    private func generatorFinding(at call: FunctionCallExprSyntax, name: String) -> [(AbsolutePosition, String)] {
        guard !configuration.approvedGeneratorTypes.contains(name) else { return [] }
        let reason = configuration.deterministicGeneratorTypes.contains(name)
            ? "The deterministic generator " + name + " supplies secret material"
            : "Review the generator " + name + " for secret material on this target"
        return [(call.positionAfterSkippingLeadingTrivia, reason)]
    }

    func isStandardComparison(_ token: TokenSyntax) -> Bool {
        guard let info = cursor(token), info["key.modulename"] as? String == "Swift" else { return false }
        return info["key.is_system"]?.isEqualTo(true) == true
    }

    func offset(_ token: TokenSyntax) -> Int64? {
        guard let info = cursor(token),
              path.matchesSourceKitFilePath(info["key.filepath"] as? String) else { return nil }
        return info["key.offset"] as? Int64
    }

    func system(_ token: TokenSyntax, _ usr: String) -> Bool {
        guard let info = cursor(token), info["key.is_system"]?.isEqualTo(true) == true else { return false }
        return info["key.usr"] as? String == usr
    }

    private func cursor(_ name: TokenSyntax) -> [String: any SourceKitRepresentable]? {
        try? Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia), arguments: arguments
        ).sendIfNotDisabled()
    }
}
