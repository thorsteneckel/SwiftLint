import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// A single, unlabeled interpolation in a string literal, with the surrounding static text retained.
struct StandardStringInterpolation {
    let literal: StringLiteralExprSyntax
    let segment: ExpressionSegmentSyntax
    let value: ExprSyntax

    init?(_ literal: StringLiteralExprSyntax) {
        guard !literal.hasError,
              let segment = literal.segments.compactMap({ $0.as(ExpressionSegmentSyntax.self) }).onlyElement,
              let argument = segment.expressions.onlyElement, argument.label == nil else { return nil }
        self.literal = literal
        self.segment = segment
        value = argument.expression
    }

    func resolvesStringValue(
        in types: SourceKitExpressionTypes,
        standardAppends: Set<ByteCount>,
        path: URL,
        compilerArguments: [String]
    ) -> Bool {
        guard types[literal] == "Swift.String", types[value] == "Swift.String",
              standardAppends.contains(ByteCount(segment.leftParen.positionAfterSkippingLeadingTrivia.utf8Offset)),
              let initializer = Self.symbol(at: segment.backslash, path: path, compilerArguments: compilerArguments)
        else { return false }
        return initializer.symbolIdentifier == "s:SS19stringInterpolationSSs013DefaultStringB0V_tcfc"
    }

    /// The compiler indexes implicit interpolation calls even inside variable initializers.
    static func standardAppends(in file: SwiftLintFile, path: URL, compilerArguments: [String]) -> Set<ByteCount> {
        let standardStringAppend = "s:s26DefaultStringInterpolationV06appendC0yyxs06CustomB11Convertible" +
            "Rzs20TextOutputStreamableRzlF"
        return standardAppends(
            matching: standardStringAppend, in: file, path: path, compilerArguments: compilerArguments
        )
    }

    static func standardAppends(
        matching usr: String, in file: SwiftLintFile, path: URL, compilerArguments: [String]
    ) -> Set<ByteCount> {
        guard let response = try? Request.index(file: path.filepath, arguments: compilerArguments).sendIfNotDisabled()
        else { return [] }
        let index = SourceKittenDictionary(response)
        return Set(index.traverseEntitiesDepthFirst { _, entity -> ByteCount? in
            guard entity.symbolIdentifier == usr,
                  let line = entity.line, let column = entity.column else { return nil }
            return file.stringView.byteOffset(forLine: line, bytePosition: column)
        })
    }

    static func symbol(at token: TokenSyntax, path: URL, compilerArguments: [String]) -> SourceKittenDictionary? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia.utf8Offset),
            arguments: compilerArguments
        )
        return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
    }
}
