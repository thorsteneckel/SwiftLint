import SwiftLintCore
import SwiftSyntax

/// Maps both rule locations to the same syntactic call without using line-based guesses.
package enum DictionaryPairIterationLocations {
    package static func pairs(in file: SwiftLintFile) -> [(Location, Location)] {
        let visitor = Visitor(file: file)
        visitor.walk(file.syntaxTree)
        return visitor.locations
    }

    private final class Visitor: SyntaxVisitor {
        let file: SwiftLintFile
        var locations: [(Location, Location)] = []

        init(file: SwiftLintFile) {
            self.file = file
            super.init(viewMode: .sourceAccurate)
        }

        override func visitPost(_ node: ForStmtSyntax) {
            guard let call = node.dictionaryPairZipCandidate, call.isStandardZip else { return }
            let token: TokenSyntax
            if let reference = call.calledExpression.as(DeclReferenceExprSyntax.self) {
                token = reference.baseName
            } else if let member = call.calledExpression.as(MemberAccessExprSyntax.self) {
                token = member.declName.baseName
            } else {
                return
            }
            locations.append((Location(file: file, position: call.positionAfterSkippingLeadingTrivia),
                              Location(file: file, position: token.positionAfterSkippingLeadingTrivia)))
        }
    }
}
