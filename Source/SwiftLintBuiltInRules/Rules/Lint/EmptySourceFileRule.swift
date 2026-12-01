import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct EmptySourceFileRule: Rule, ShebangLineReportingRule {
    var configuration = EmptySourceFileConfiguration()

    var shouldLintEmptyFiles: Bool { true }

    static let description = RuleDescription(
        identifier: "empty_source_file",
        name: "Empty Source File",
        description: "Avoid Swift source files without declarations or executable content",
        rationale: """
            This optional rule reports a file with no declarations or executable statements. Imports count as
            declarations; macro invocations other than diagnostic directives count as content because their
            expansion is unknown. A declaration in any conditional-compilation branch counts as content even
            when that branch is inactive in the current build. Files with syntax errors are skipped.

            Comment-only files, including license and marker files, are allowed by default. Directive-only files,
            including an empty conditional-compilation block, diagnostic directives, source-location directives,
            and a shebang, are also allowed by default. Set `allow_comment_only` or `allow_directive_only` to false
            to report the respective kind. When both comments and directives are present, either enabled option
            allows the file. Generated files are not identified automatically; use SwiftLint's file exclusions for
            generated sources or intentional marker files. This rule never deletes or corrects files.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "// Copyright notice",
            "/* marker */",
            "#if DEBUG\n#endif",
            "#warning(\"notice\")",
            "#sourceLocation(file: \"generated.swift\", line: 42)",
            "import Foundation",
            "struct Example {}",
            "print(\"hello\")",
            "#file",
            "#someMacro()".asExample(excludeFromDocumentation: true),
            "#if DEBUG\nstruct DebugOnly {}\n#endif".asExample(configuration: ["allow_directive_only": false]),
            "#if DEBUG\n#if OTHER\nstruct S {}\n#endif\n#endif".asExample(configuration: [
                "allow_directive_only": false,
            ]),
            "#!/usr/bin/env swift\n".asExample(testMultiByteOffsets: false),
            "// marker\n#if DEBUG\n#endif".asExample(configuration: ["allow_directive_only": false]),
            "#if DEBUG\n#endif".asExample(configuration: ["allow_comment_only": false]),
            "struct Broken {".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "".asExample(testMultiByteOffsets: false, testWrappingInComment: false, testDisableCommand: false),
            "\n".asExample(testMultiByteOffsets: false, testWrappingInComment: false, testDisableCommand: false),
            " \t\r\n".asExample(testMultiByteOffsets: false, testWrappingInComment: false, testDisableCommand: false),
            "// marker".asExample(configuration: ["allow_comment_only": false], testMultiByteOffsets: false,
                                  testWrappingInComment: false, testDisableCommand: false),
            "/* Copyright */".asExample(configuration: ["allow_comment_only": false], testMultiByteOffsets: false,
                                        testWrappingInComment: false, testDisableCommand: false),
            "#if DEBUG\n#endif".asExample(configuration: ["allow_directive_only": false],
                                          testMultiByteOffsets: false, testWrappingInComment: false,
                                          testDisableCommand: false),
            "#warning(\"notice\")".asExample(configuration: ["allow_directive_only": false],
                                             testMultiByteOffsets: false, testWrappingInComment: false,
                                             testWrappingInString: false, testDisableCommand: false),
            "#!/usr/bin/env swift\n".asExample(configuration: ["allow_directive_only": false],
                                               testMultiByteOffsets: false, testWrappingInComment: false,
                                               testDisableCommand: false),
            "#!/usr/bin/env swift".asExample(configuration: ["allow_directive_only": false],
                                             testMultiByteOffsets: false, testWrappingInComment: false,
                                             testDisableCommand: false),
            "// marker\n#if DEBUG\n#endif".asExample(configuration: [
                "allow_comment_only": false,
                "allow_directive_only": false,
            ], testMultiByteOffsets: false, testWrappingInComment: false, testDisableCommand: false),
        ])
    )

    func makeViolation(file: SwiftLintFile, violation: ReasonedRuleViolation) -> StyleViolation {
        // SourceKitten's StringView cannot map an offset exactly at EOF, including an empty file. The physical
        // line comes from SwiftSyntax; SwiftLint's character positions use UTF-16 columns.
        let line = file.locationConverter.location(for: violation.position).line
        let contents = file.contents.utf16
        let lastNewline = contents.lastIndex { $0 == 10 || $0 == 13 }
        let lineStart = lastNewline.map { contents.index(after: $0) } ?? contents.startIndex
        let column = contents.distance(from: lineStart, to: contents.endIndex) + 1
        return StyleViolation(
            ruleDescription: Self.description,
            severity: violation.severity ?? configuration.severity,
            location: Location(file: file.path, line: line, character: column),
            reason: violation.reason
        )
    }
}

private extension EmptySourceFileRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: SourceFileSyntax) {
            guard !node.hasError, !hasContent(node.statements) else { return }
            if configuration.allowDirectiveOnly, node.shebang != nil || hasDirective(node.statements) {
                return
            }
            if configuration.allowCommentOnly, hasComment(node) {
                return
            }
            // Report at the end so a file-wide disable command earlier in the file applies to this diagnostic.
            violations.append(node.endOfFileToken.positionAfterSkippingLeadingTrivia)
        }

        private func hasContent(_ items: CodeBlockItemListSyntax) -> Bool {
            for item in items {
                if let conditional = item.item.as(IfConfigDeclSyntax.self) {
                    if conditional.clauses.contains(where: { clause in
                        clause.elements?.as(CodeBlockItemListSyntax.self).map(hasContent) ?? false
                    }) {
                        return true
                    }
                } else if !isDirective(item) {
                    return true
                }
            }
            return false
        }

        private func hasDirective(_ items: CodeBlockItemListSyntax) -> Bool {
            items.contains { $0.item.as(IfConfigDeclSyntax.self) != nil || isDirective($0) }
        }

        private func isDirective(_ item: CodeBlockItemSyntax) -> Bool {
            if item.item.as(PoundSourceLocationSyntax.self) != nil {
                return true
            }
            guard let macro = item.item.as(MacroExpansionExprSyntax.self), macro.moduleSelector == nil else {
                return false
            }
            return ["warning", "error"].contains(macro.macroName.text)
        }

        private func hasComment(_ node: SourceFileSyntax) -> Bool {
            node.tokens(viewMode: .sourceAccurate).contains { token in
                token.leadingTrivia.contains(where: \.isComment) || token.trailingTrivia.contains(where: \.isComment)
            }
        }
    }
}
