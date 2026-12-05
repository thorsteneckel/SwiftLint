import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct DuplicateTupleAssignmentTargetRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "duplicate_tuple_assignment_target",
        name: "Duplicate Tuple Assignment Target",
        description: "Avoid assigning multiple tuple elements to the same local variable",
        rationale: """
            This optional advisory reports repeated references to a provably identical local variable on the left
            side of a tuple assignment. It diagnoses each repeated target after its first occurrence; `_` is a
            discard, not a target. No correction is offered because assignments and their right-hand side can
            have side effects or ordering requirements.

            The syntax-only lookup recognizes simple initialized `var` bindings declared earlier in the current
            callable, including through unambiguous enclosing blocks and implicit closure captures. It tracks
            declarations across ordinary intervening statements and resolves shadowing within nested blocks.
            Where scope or binding identity is uncertain, it deliberately does not report. In particular, it skips
            explicit closure signatures, pattern-binding conditions, conditional compilation, macros and unknown
            declarations as scope boundaries or barriers. Property wrappers, computed variables, member accesses,
            subscripts, escaped or non-ASCII names, labeled targets and malformed syntax are excluded. Both the
            tuple target and its nested tuple elements must consist only of simple identifiers or discards.
            Assignment expressions embedded in another expression are not checked. This policy is a conservative
            Swift-specific approximation and does not resolve compiler types, overloaded symbols or macro output.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func f() { var x = 0; var y = 0; (x, y) = (1, 2) }",
            "func f() { var x = 0; (x, _) = (1, 2) }",
            "func f() { var x = 0; (x, self.x) = (1, 2) }",
            "func f() { var x = 0; (x, values[0], x) = (1, 2, 3) }",
            "func f() { let x = 0; (x, x) = (1, 2) }".asExample(excludeFromDocumentation: true),
            "func f() { var x = 0; let x = 1; (x, x) = (1, 2) }"
                .asExample(excludeFromDocumentation: true),
            "func f() { var café = 0; (café, café) = (1, 2) }",
            "func f() { var x = 0; let body = { [x] in (x, x) = (1, 2) } }"
                .asExample(excludeFromDocumentation: true),
            "func f() { var x = 0; guard let y else { return }; (x, x) = (1, 2) }",
            "func f() { var x = 0; #if DEBUG\n print(x)\n #endif\n (x, x) = (1, 2) }",
            "func f() { var x = 0; (x, x) = (1, 2)".asExample(excludeFromDocumentation: true),
            "let body = { var x = 0; (x, x) = (1, 2)".asExample(excludeFromDocumentation: true),
            "var value: Int { var x = 0; (x, x) = (1, 2)".asExample(excludeFromDocumentation: true),
            "func f() {\n#if DEBUG\n var x = 0\n (x, x) = (1, 2)\n#endif"
                .asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "func f() { var x = 0; (x, ↓x) = (1, 2) }",
            "func f() { var x = 0; work(); let other = 1; (x, ↓x) = (other, 2) }",
            "func f() { var x = 0; (x, _, ↓x) = (1, 2, 3) }",
            "func f() { var x = 0; (x, (↓x, ↓x)) = (1, (2, 3)) }",
            "func f() { var x = 0; if ready { (x, ↓x) = (1, 2) } }",
            "func f() { var x = 0; let body = { (x, ↓x) = (1, 2) } }",
            "func f() { var x = 0; if ready { var x = 1; (x, ↓x) = (2, 3) } }",
            "func f() { if ready { var x = 0; (x, ↓x) = (1, 2) }"
                .asExample(excludeFromDocumentation: true),
        ])
    )
}

private extension DuplicateTupleAssignmentTargetRule {
    enum ScopeMatch {
        case notFound, localVariable, blocked
    }

    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ items: CodeBlockItemListSyntax) {
            guard !items.hasError, !hasIncompleteEnclosingBody(items), isInsideCallable(Syntax(items)) else { return }
            for item in items {
                guard let sequence = item.item.as(SequenceExprSyntax.self), !sequence.hasError else { continue }
                let elements = Array(sequence.elements)
                guard elements.count >= 3, let tuple = elements.first?.as(TupleExprSyntax.self),
                      elements[1].is(AssignmentExprSyntax.self),
                      let targets = targets(in: tuple) else { continue }
                var seen = Set<String>()
                for target in targets {
                    let name = target.text
                    if !seen.insert(name).inserted, resolvesToLocalVariable(name, in: items, before: item.id) {
                        violations.append(target.positionAfterSkippingLeadingTrivia)
                    }
                }
            }
        }

        private func targets(in tuple: TupleExprSyntax) -> [TokenSyntax]? {
            guard tuple.elements.count >= 2 else { return nil }
            var result: [TokenSyntax] = []
            for element in tuple.elements {
                guard element.label == nil else { return nil }
                if element.expression.is(DiscardAssignmentExprSyntax.self) {
                    continue
                }
                if let nested = element.expression.as(TupleExprSyntax.self), let names = targets(in: nested) {
                    result.append(contentsOf: names)
                } else if let reference = element.expression.as(DeclReferenceExprSyntax.self),
                          reference.argumentNames == nil, isSimpleName(reference.baseName.text) {
                    result.append(reference.baseName)
                } else {
                    return nil
                }
            }
            return result
        }

        private func isSimpleName(_ name: String) -> Bool {
            guard name != "_", let first = name.utf8.first,
                  (65...90).contains(first) || (97...122).contains(first) || first == 95 else { return false }
            return name.utf8.dropFirst().allSatisfy {
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95
            }
        }

        private func resolvesToLocalVariable(
            _ name: String, in items: CodeBlockItemListSyntax, before itemID: SyntaxIdentifier
        ) -> Bool {
            guard !items.hasError, !hasIncompleteEnclosingBody(items) else { return false }
            let entries = Array(items)
            guard let index = entries.firstIndex(where: { $0.id == itemID }) else { return false }
            var found = false
            for (position, item) in entries.enumerated() where position != index {
                switch scopeMatch(for: item, name: name, declaredBefore: position < index) {
                case .blocked:
                    return false
                case .localVariable:
                    guard !found else { return false }
                    found = true
                case .notFound:
                    break
                }
            }
            if found {
                return true
            }

            guard let parent = items.parent, canSearchOuterScope(from: parent),
                  let (outer, outerItemID) = enclosingItem(from: parent) else { return false }
            return resolvesToLocalVariable(name, in: outer, before: outerItemID)
        }

        private func scopeMatch(for item: CodeBlockItemSyntax, name: String, declaredBefore: Bool) -> ScopeMatch {
            if let variable = item.item.as(VariableDeclSyntax.self) {
                return scopeMatch(for: variable, name: name, declaredBefore: declaredBefore)
            }
            if let function = item.item.as(FunctionDeclSyntax.self) {
                return function.attributes.isEmpty && isSimpleName(function.name.text) && function.name.text != name
                    ? .notFound : .blocked
            }
            if let guardStatement = item.item.as(GuardStmtSyntax.self) {
                return guardStatement.conditions.allSatisfy { $0.condition.as(ExprSyntax.self) != nil }
                    ? .notFound : .blocked
            }
            return item.item.as(DeclSyntax.self) != nil || item.item.is(MacroExpansionExprSyntax.self)
                ? .blocked : .notFound
        }

        private func scopeMatch(for variable: VariableDeclSyntax, name: String, declaredBefore: Bool) -> ScopeMatch {
            guard variable.attributes.isEmpty, variable.modifiers.isEmpty else { return .blocked }
            var found = false
            for binding in variable.bindings {
                guard let identifier = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                      isSimpleName(identifier.text) else { return .blocked }
                guard identifier.text == name else { continue }
                guard declaredBefore, !found, variable.bindingSpecifier.tokenKind == .keyword(.var),
                      binding.initializer != nil, binding.accessorBlock == nil else { return .blocked }
                found = true
            }
            return found ? .localVariable : .notFound
        }

        private func canSearchOuterScope(from parent: Syntax) -> Bool {
            if let closure = parent.as(ClosureExprSyntax.self) {
                return closure.signature == nil
            }
            guard let body = parent.as(CodeBlockSyntax.self), let owner = body.parent else { return false }
            if let conditional = owner.as(IfExprSyntax.self) {
                return conditional.conditions.allSatisfy { $0.condition.as(ExprSyntax.self) != nil }
            }
            if let loop = owner.as(WhileStmtSyntax.self) {
                return loop.conditions.allSatisfy { $0.condition.as(ExprSyntax.self) != nil }
            }
            return owner.is(DoStmtSyntax.self) || owner.is(DeferStmtSyntax.self) || owner.is(RepeatStmtSyntax.self)
        }

        private func enclosingItem(from parent: Syntax) -> (CodeBlockItemListSyntax, SyntaxIdentifier)? {
            var ancestor = parent.parent
            while let node = ancestor {
                if let item = node.as(CodeBlockItemSyntax.self),
                   let outer = item.parent?.as(CodeBlockItemListSyntax.self) {
                    return (outer, item.id)
                }
                if node.is(SourceFileSyntax.self) || node.is(MemberBlockSyntax.self) {
                    return nil
                }
                ancestor = node.parent
            }
            return nil
        }

        private func hasIncompleteEnclosingBody(_ items: CodeBlockItemListSyntax) -> Bool {
            var ancestor = items.parent
            while let node = ancestor {
                if node.is(IfConfigDeclSyntax.self), node.hasError {
                    return true
                }
                if node.is(CodeBlockSyntax.self) || node.is(ClosureExprSyntax.self) ||
                    node.is(AccessorBlockSyntax.self) || node.is(SwitchExprSyntax.self) {
                    return node.hasError
                }
                if node.is(SourceFileSyntax.self) {
                    return false
                }
                ancestor = node.parent
            }
            return false
        }

        private func isInsideCallable(_ node: Syntax) -> Bool {
            var ancestor: Syntax? = node
            while let current = ancestor {
                if current.is(FunctionDeclSyntax.self) || current.is(InitializerDeclSyntax.self) ||
                    current.is(DeinitializerDeclSyntax.self) || current.is(ClosureExprSyntax.self) ||
                    current.is(AccessorBlockSyntax.self) {
                    return true
                }
                if current.is(SourceFileSyntax.self) || current.is(MemberBlockSyntax.self) {
                    return false
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
