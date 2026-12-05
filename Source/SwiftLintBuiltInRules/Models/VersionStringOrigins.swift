import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// Recognizes strings carrying release versions from Foundation, Apple SDKs and SwiftPM.
struct VersionStringOrigins {
    enum Operand { case version, literal }

    let path: URL
    let arguments: [String]
    let constants: FileLocalConstants

    func operand(_ expression: ExprSyntax) -> Operand? {
        var current = expression
        var visited = Set<Int>()
        while let value = constants.value(of: current, in: path, arguments: arguments, visited: &visited) {
            if let item = value.as(TupleExprSyntax.self)?.elements.onlyElement, item.label == nil,
               item.trailingComma == nil {
                current = item.expression
            } else if let member = value.as(MemberAccessExprSyntax.self) {
                return isVersionProperty(member) ? .version : nil
            } else if let cast = value.as(AsExprSyntax.self), cast.questionOrExclamationMark?.text == "!",
                      isBundleVersionCast(cast) {
                return .version
            } else if let unwrap = value.as(ForceUnwrapExprSyntax.self),
                      let group = unwrap.expression.as(TupleExprSyntax.self)?.elements.onlyElement,
                      let cast = group.expression.as(AsExprSyntax.self), cast.questionOrExclamationMark?.text == "?",
                      isBundleVersionCast(cast) {
                return .version
            } else {
                guard let text = value.as(StringLiteralExprSyntax.self)?.representedLiteralValue else { return nil }
                let version = #/[0-9]+(?:\.[0-9]+){1,2}(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?/#
                return text.wholeMatch(of: version) == nil ? nil : .literal
            }
        }
        return nil
    }

    private func isVersionProperty(_ member: MemberAccessExprSyntax) -> Bool {
        let name = member.declName.baseName
        guard ["description", "systemVersion", "operatingSystemVersionString"].contains(name.text),
              let symbol = resolved(name) else { return false }
        return symbol == ["PackageDescription", "Version", "description"] ||
            symbol == ["Foundation", "ProcessInfo", "operatingSystemVersionString"] ||
            symbol == ["UIKit", "UIDevice", "systemVersion"] ||
            symbol == ["WatchKit", "WKInterfaceDevice", "systemVersion"]
    }

    private func isBundleVersionCast(_ cast: AsExprSyntax) -> Bool {
        guard let type = cast.type.as(IdentifierTypeSyntax.self)?.name, resolved(type) == ["Swift", "String"]
        else { return false }
        let key: ExprSyntax
        if let call = cast.expression.as(FunctionCallExprSyntax.self), let item = call.arguments.onlyElement,
           let label = item.label, label.text == "forInfoDictionaryKey",
           resolved(label) == ["Foundation", "Bundle", "object(forInfoDictionaryKey:)"] {
            key = item.expression
        } else if let subscriptCall = cast.expression.as(SubscriptCallExprSyntax.self),
                  let chain = subscriptCall.calledExpression.as(OptionalChainingExprSyntax.self),
                  let property = chain.expression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                  resolved(property) == ["Foundation", "Bundle", "infoDictionary"],
                  let item = subscriptCall.arguments.onlyElement, item.label == nil {
            key = item.expression
        } else {
            return false
        }
        var visited = Set<Int>()
        return constants.value(of: key, in: path, arguments: arguments, visited: &visited)?
            .as(StringLiteralExprSyntax.self)?.representedLiteralValue == "CFBundleShortVersionString"
    }

    func integerInitializers(in file: SwiftLintFile) -> Set<AbsolutePosition> {
        guard let response = try? Request.index(file: path.filepath, arguments: arguments).sendIfNotDisabled()
        else { return [] }
        let initializers = [
            "s:s17FixedWidthIntegerPsE_5radixxSgqd___SitcSyRd__lufc",
            "s:s17FixedWidthIntegerPsEyxSgSScfc",
        ]
        return Set(SourceKittenDictionary(response).traverseEntitiesDepthFirst { _, entity in
            guard entity.kind == "source.lang.swift.ref.function.constructor", let usr = entity.symbolIdentifier,
                  initializers.contains(usr), let line = entity.line, let column = entity.column else { return nil }
            return file.locationConverter.position(ofLine: Int(line), column: Int(column))
        })
    }

    func resolved(_ token: TokenSyntax) -> [String]? {
        ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments, requiringSystem: true)?.components
    }
}
