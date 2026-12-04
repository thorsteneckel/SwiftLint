import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct MixedNumberedLocalNamesRule: Rule {
    var configuration = MixedNumberedLocalNamesConfiguration()

    static let description = RuleDescription(
        identifier: "mixed_numbered_local_names",
        name: "Mixed Numbered Local Names",
        description: "Review mixed digit-suffix styles among local names in a function body",
        rationale: """
            A project may prefer consistent numbering for related local names. This optional heuristic compares
            direct, single-name local bindings in the same function body. It recognizes ASCII letter stems of at
            least three characters that start lowercase, followed by digits, with or without one underscore, such as
            `frame1` and `frame_2` or `frameBuffer1` and `frameBuffer_2`. The first spelling establishes the local
            style; later conflicting spellings are reported. `weak`, `unowned`, and `nonisolated` local bindings
            are included. Configure `excluded_stems` for domain terms that should not be compared.

            A shared stem does not prove that names are related, and neither spelling is universally preferred.
            The check excludes top-level and member names, parameters, closures, nested control-flow blocks,
            uppercase-initial and Unicode names, short stems, multi-binding declarations, other declaration
            modifiers, and malformed functions. It
            resets at direct conditional-compilation and macro or attribute boundaries, and does not inspect nested
            closure or block bodies as boundaries. Attributed enclosing declarations, attributed enclosing
            closure signatures, and macro or conditional ancestors are excluded. Existing `identifier_name`
            settings may already prohibit underscores; coordinate the two policies.
            No automatic rename is offered.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func f() { let frame1 = 1; let frame2 = 2 }",
            "func f() { let frame_1 = 1; let frame_2 = 2 }",
            "func f() { let frame1 = 1; let other_2 = 2 }",
            "func f() { let v1 = 1; let v_2 = 2 }",
            "func f() { let SHA256 = 1; let SHA_512 = 2 }",
            "func f() { let frameBuffer1 = 1; let frameBuffer2 = 2 }",
            "func f() { let frameBuffer1 = 1; let framebuffer_2 = 2 }",
            "func f() { let frameBuffer1 = 1; let frameBuffer_2 = 2 }"
                .asExample(configuration: ["excluded_stems": ["frameBuffer"]]),
            "func f() { let frame1 = 1; let frame_2 = 2 }"
                .asExample(configuration: ["excluded_stems": ["frame"]]),
            "let frame1 = 1\nlet frame_2 = 2",
            "func f() { let frame1 = 1; if flag { let frame_2 = 2 } }",
            "func f() { let frame1 = 1\n#if DEBUG\nwork()\n#endif\nlet frame_2 = 2 }",
            "func f() { let frame1 = 1; #example(); let frame_2 = 2 }",
            "func f() { let frame1 = #example(); let frame_2 = 2 }",
            "func f() { let frame1 = 1, frame_2 = 2 }",
            "func f() { let frame1 = 1; let frame_2 = 2".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "func f() { let frame1 = 1; let ↓frame_2 = 2 }",
            "func f() { let frame_1 = 1; let ↓frame2 = 2 }",
            "func f() { let frameBuffer1 = 1; let ↓frameBuffer_2 = 2 }",
            "func f() { let frameBuffer_1 = 1; let ↓frameBuffer2 = 2 }",
            "func f(_ obj: AnyObject) { weak var frame1: AnyObject? = obj; weak var ↓frame_2: AnyObject? = obj }",
            "func f(_ obj: AnyObject) { unowned let frame1 = obj; unowned let ↓frame_2 = obj }",
            ("func f(_ obj: AnyObject) { nonisolated(unsafe) let frame1 = obj; " +
                "nonisolated(unsafe) let ↓frame_2 = obj }").asExample(),
            "func f() { let frame1 = 1; let ↓frame_2 = 2; let ↓frame_3 = 3 }",
            "func f() { let frame1 = 1; let other_1 = 1; let ↓frame_2 = 2; let ↓other2 = 2 }",
            "func f() { let emoji = \"😀\"; let frame1 = 1; let ↓frame_2 = 2 }"
                .asExample(testWrappingInString: false),
        ])
    )
}

private extension MixedNumberedLocalNamesRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: CodeBlockItemListSyntax) {
            guard let block = node.parent?.as(CodeBlockSyntax.self),
                  let function = block.parent?.as(FunctionDeclSyntax.self),
                  !function.hasError, function.attributes.isEmpty, !hasExcludedAncestor(node) else { return }

            var firstStyle: [String: Bool] = [:]
            for item in node {
                if isBoundary(item) {
                    firstStyle.removeAll()
                    continue
                }
                guard let declaration = item.item.as(VariableDeclSyntax.self),
                      declaration.attributes.isEmpty,
                      declaration.modifiers.allSatisfy({ ["weak", "unowned", "nonisolated"].contains($0.name.text) }),
                      declaration.bindings.count == 1, let binding = declaration.bindings.first,
                      let pattern = binding.pattern.as(IdentifierPatternSyntax.self),
                      pattern.identifier.presence == .present,
                      case .identifier = pattern.identifier.tokenKind,
                      let name = numberedName(pattern.identifier.text),
                      !configuration.excludedStems.contains(name.stem) else { continue }
                if let originalStyle = firstStyle[name.stem] {
                    if originalStyle != name.hasSeparator {
                        violations.append(pattern.identifier.positionAfterSkippingLeadingTrivia)
                    }
                } else {
                    firstStyle[name.stem] = name.hasSeparator
                }
            }
        }

        private func numberedName(_ text: String) -> NumberedName? {
            let bytes = Array(text.utf8)
            var endOfStem = bytes.count
            while endOfStem > 0, (48...57).contains(bytes[endOfStem - 1]) {
                endOfStem -= 1
            }
            guard endOfStem < bytes.count else { return nil }
            let hasSeparator = endOfStem > 0 && bytes[endOfStem - 1] == 95
            if hasSeparator {
                endOfStem -= 1
            }
            let stemBytes = bytes[..<endOfStem]
            guard stemBytes.count >= 3, let first = stemBytes.first, (97...122).contains(first),
                  stemBytes.allSatisfy({ (97...122).contains($0) || (65...90).contains($0) }) else { return nil }
            return NumberedName(stem: String(decoding: stemBytes, as: UTF8.self), hasSeparator: hasSeparator)
        }

        private func isBoundary(_ item: CodeBlockItemSyntax) -> Bool {
            if item.item.as(IfConfigDeclSyntax.self) != nil {
                return true
            }
            let scanner = MacroBoundaryVisitor(viewMode: .sourceAccurate)
            scanner.walk(item)
            return scanner.found
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(IfConfigClauseSyntax.self) || current.is(MacroExpansionExprSyntax.self) ||
                    current.is(MacroExpansionDeclSyntax.self) || current.is(AttributeSyntax.self) {
                    return true
                }
                if let attributed = current.asProtocol((any WithAttributesSyntax).self),
                   !attributed.attributes.isEmpty {
                    return true
                }
                if let closure = current.as(ClosureExprSyntax.self),
                   let signature = closure.signature, !signature.attributes.isEmpty {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }

    final class MacroBoundaryVisitor: SyntaxVisitor {
        private(set) var found = false

        override func visit(_: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind {
            found = true
            return .skipChildren
        }

        override func visit(_: MacroExpansionDeclSyntax) -> SyntaxVisitorContinueKind {
            found = true
            return .skipChildren
        }

        override func visit(_: AttributeSyntax) -> SyntaxVisitorContinueKind {
            found = true
            return .skipChildren
        }

        override func visit(_: CodeBlockSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    }
}

private struct NumberedName {
    let stem: String
    let hasSeparator: Bool
}
