import Foundation
import SwiftLintCore
import SwiftSyntax

extension CommentedOutCodeRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private var contextMarkerLines: Set<Int> = []
        private var containsCommentFence = false
        private var literalCommentLines: Set<Int> = []
        private var lineIndex = CommentedOutCodeLineIndex([])
        private var groupLimits: CommentedOutCodeGroupLimits?
        private var cachedLineText: [Int: String] = [:]
        private var excludedLinePositions: Set<Int> = []

        override func visitPost(_ node: SourceFileSyntax) {
            let contents = file.contents
            let bytes = Array(contents.utf8)
            lineIndex = CommentedOutCodeLineIndex(bytes)
            groupLimits = CommentedOutCodeGroupLimits(node, lineIndex: lineIndex) {
                locationConverter.location(for: $0).line
            }
            indexLiteralCommentLines(in: node)
            let firstToken = node.shebang?.nextToken(viewMode: .sourceAccurate) ??
                node.firstToken(viewMode: .sourceAccurate)
            let firstTokenGenerated = firstToken.map { hasGeneratedMarker($0.leadingTrivia, at: $0.position) } == true
            let shebangGenerated = node.shebang.map {
                hasGeneratedMarker($0.trailingTrivia, at: $0.endPositionBeforeTrailingTrivia)
            } == true
            let generatedHeader = firstTokenGenerated || shebangGenerated
            guard !generatedHeader else { return }
            var group: [CommentLine] = []

            for token in node.tokens(viewMode: .sourceAccurate) {
                indexContext(token.leadingTrivia, at: token.position)
                indexContext(token.trailingTrivia, at: token.endPositionBeforeTrailingTrivia)
            }
            guard !containsCommentFence else { return }
            for token in node.tokens(viewMode: .sourceAccurate) {
                inspect(token.leadingTrivia, at: token.position, group: &group)
                inspect(token.trailingTrivia, at: token.endPositionBeforeTrailingTrivia, group: &group)
            }
            report(group)
        }

        private func indexLiteralCommentLines(in node: SourceFileSyntax) {
            var group: [CommentLine] = []
            for token in node.tokens(viewMode: .sourceAccurate) {
                indexLiteralCommentLines(token.leadingTrivia, at: token.position, group: &group)
                indexLiteralCommentLines(
                    token.trailingTrivia,
                    at: token.endPositionBeforeTrailingTrivia,
                    group: &group
                )
            }
            recordLiteralLines(group)
        }

        private func indexLiteralCommentLines(
            _ trivia: Trivia,
            at start: AbsolutePosition,
            group: inout [CommentLine]
        ) {
            var position = start
            for piece in trivia {
                switch piece {
                case .lineComment(let comment):
                    if groupLimits?.contains(position) != true, groupLimits?.isSafeDirective(at: position) != true,
                       lineIndex.isStandaloneComment(at: position),
                       let text = codeBeforeDirective(comment, at: position) {
                        let line = locationConverter.location(for: position).line
                        if let previous = group.last, previous.line + 1 != line {
                            recordLiteralLines(group)
                            group.removeAll(keepingCapacity: true)
                        }
                        group.append(CommentLine(line: line, position: position, text: text))
                    } else {
                        recordLiteralLines(group)
                        group.removeAll(keepingCapacity: true)
                    }
                case .blockComment(let comment):
                    recordLiteralLines(group)
                    group.removeAll(keepingCapacity: true)
                    if lineIndex.isStandaloneComment(at: position), comment.utf8.prefix(8197).count <= 8196 {
                        let raw = String(comment.dropFirst(2).dropLast(2))
                        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n")
                            .components(separatedBy: .newlines)
                        let normalized = lines.compactMap(normalizedBlockLine)
                        if normalized.count == lines.count {
                            recordLiteralLines(
                                source: normalized.joined(separator: "\n"),
                                firstLine: locationConverter.location(for: position).line
                            )
                        }
                    }
                default:
                    break
                }
                position += piece.sourceLength
            }
        }

        private func recordLiteralLines(_ group: [CommentLine]) {
            guard (2...40).contains(group.count), let first = group.first else { return }
            recordLiteralLines(source: group.map(\.text).joined(separator: "\n"), firstLine: first.line)
        }

        private func recordLiteralLines(source: String, firstLine: Int) {
            guard source.utf8.count <= 8192, source.components(separatedBy: "\n").count <= 40 else { return }
            let tree = SwiftLintFile(contents: source).syntaxTree
            guard !tree.hasError else { return }
            for index in CommentedOutCodeGroupLimits.literalLineIndexes(in: source, tree: tree) {
                literalCommentLines.insert(firstLine + index)
            }
        }

        private func hasGeneratedMarker(_ trivia: Trivia, at start: AbsolutePosition) -> Bool {
            var position = start
            for piece in trivia {
                switch piece {
                case .lineComment(let comment), .blockComment(let comment),
                     .docLineComment(let comment), .docBlockComment(let comment):
                    let startLine = locationConverter.location(for: position).line
                    let lines = comment.replacingOccurrences(of: "\r\n", with: "\n")
                        .components(separatedBy: .newlines)
                    if lines.enumerated().contains(where: { offset, line in
                        guard !literalCommentLines.contains(startLine + offset) else { return false }
                        let text = normalizedCommentLine(line)
                        let markers = ["generated by", "automatically generated", "generated file", "do not edit"]
                        return markers.contains(where: text.hasPrefix) ||
                            (text.hasPrefix("this file") && markers.contains(where: text.contains))
                    }) { return true }
                default:
                    break
                }
                position += piece.sourceLength
            }
            return false
        }

        private func indexContext(_ trivia: Trivia, at start: AbsolutePosition) {
            var position = start
            for piece in trivia {
                let comment: String?
                switch piece {
                case .lineComment(let text), .blockComment(let text),
                     .docLineComment(let text), .docBlockComment(let text): comment = text
                default: comment = nil
                }
                if let comment {
                    let startLine = locationConverter.location(for: position).line
                    let lines = comment.replacingOccurrences(of: "\r\n", with: "\n")
                        .components(separatedBy: .newlines)
                    let markerText = lines.enumerated().filter { !literalCommentLines.contains(startLine + $0.offset) }
                        .map(\.element).joined(separator: "\n")
                    if hasMarkdownFence(markerText) { containsCommentFence = true }
                    if hasContextMarker(markerText) || hasTaskMarker(markerText) {
                        contextMarkerLines.insert(locationConverter.location(for: position).line)
                        contextMarkerLines.insert(locationConverter.location(for: position + piece.sourceLength).line)
                    }
                }
                position += piece.sourceLength
            }
        }

        private func normalizedCommentLine(_ line: String) -> String {
            var content = line.trimmingCharacters(in: .whitespaces).lowercased()
            if content.hasPrefix("///") || content.hasPrefix("/**") {
                content = String(content.dropFirst(3))
            } else if content.hasPrefix("//") || content.hasPrefix("/*") {
                content = String(content.dropFirst(2))
            } else if content.hasPrefix("*") {
                content = String(content.dropFirst())
            }
            return content.trimmingCharacters(in: .whitespaces)
        }

        private func hasMarkdownFence(_ text: String) -> Bool {
            text.components(separatedBy: .newlines).contains { line in
                let content = normalizedCommentLine(line)
                return content.hasPrefix("```") || content.hasPrefix("~~~")
            }
        }

        private func hasContextMarker(_ text: String) -> Bool {
            let markers = [
                "copyright", "license", "spdx", "example", "for example", "usage", "z. b.",
                "sample", "pseudocode", "snippet",
                "generated by", "automatically generated", "generated file", "do not edit",
                "swift-format:", "sourcery:",
            ]
            return text.components(separatedBy: .newlines).contains { line in
                let content = normalizedCommentLine(line)
                if content.hasPrefix("this file"), content.contains("generated by") { return true }
                return markers.contains { marker in
                    guard content.hasPrefix(marker) else { return false }
                    if marker.hasSuffix(":") { return true }
                    guard let next = content.dropFirst(marker.count).first else { return true }
                    return next.isWhitespace || next == ":" || next == "-"
                }
            }
        }

        private func hasTaskMarker(_ text: String) -> Bool {
            let names = ["todo", "fixme", "xxx", "hack", "note", "warning", "remark", "mark"]
            return text.components(separatedBy: .newlines).contains { line in
                let content = normalizedCommentLine(line)
                return names.contains { name in
                    content == name || content.hasPrefix(name + ":") || content.hasPrefix(name + "(") ||
                        content.hasPrefix(name + " ") || content.hasPrefix(name + "\t")
                }
            }
        }

        private func inspect(
            _ trivia: Trivia,
            at start: AbsolutePosition,
            group: inout [CommentLine]
        ) {
            var position = start
            for piece in trivia {
                if case let .lineComment(comment) = piece {
                    if groupLimits?.contains(position) == true || groupLimits?.isSafeDirective(at: position) == true {
                        report(group)
                        group.removeAll(keepingCapacity: true)
                        position += piece.sourceLength
                        continue
                    }
                    let isStandalone = lineIndex.isStandaloneComment(at: position)
                    let text = isStandalone ? codeBeforeDirective(comment, at: position) : nil
                    let line = locationConverter.location(for: position).line
                    if !isStandalone || text == nil {
                        report(group)
                        group.removeAll(keepingCapacity: true)
                    } else if let text {
                        if let previous = group.last, previous.line + 1 != line {
                            report(group)
                            group.removeAll(keepingCapacity: true)
                        }
                        let prefix = text.utf8.prefix { $0 == 32 || $0 == 9 }.count
                        group.append(CommentLine(line: line, position: position.advanced(by: 2 + prefix), text: text))
                    }
                } else if case let .blockComment(comment) = piece {
                    report(group)
                    group.removeAll(keepingCapacity: true)
                    inspectBlock(comment, at: position)
                }
                position += piece.sourceLength
            }
        }

        private func codeBeforeDirective(_ comment: String, at position: AbsolutePosition) -> String? {
            let offset = position.utf8Offset
            if let cached = cachedLineText[offset] { return cached }
            if excludedLinePositions.contains(offset) { return nil }
            if comment.utf8.prefix(8195).count > 8194 {
                let oversized = String(repeating: " ", count: 8193)
                cachedLineText[offset] = oversized
                return oversized
            }
            let text = String(comment.dropFirst(2))
            let result = codeBeforeDirective(text)
            if let result { cachedLineText[offset] = result } else { excludedLinePositions.insert(offset) }
            return result
        }

        private func codeBeforeDirective(_ text: String) -> String? {
            guard let marker = text.range(of: "swiftlint:") else { return text }
            let markerOffset = text[..<marker.lowerBound].utf8.count
            let tree = SwiftLintFile(contents: text).syntaxTree
            let inLiteral = tree.tokens(viewMode: .sourceAccurate).contains { token in
                guard token.positionAfterSkippingLeadingTrivia.utf8Offset <= markerOffset,
                      markerOffset < token.endPositionBeforeTrailingTrivia.utf8Offset else { return false }
                switch token.tokenKind {
                case .stringSegment, .regexLiteralPattern: return true
                default: return false
                }
            }
            if inLiteral { return text }
            let command = Command(commandString: String(text[marker.lowerBound...]), line: 1, range: 0..<0)
            guard command.action != .invalid, command.modifier != .invalid, !command.ruleIdentifiers.isEmpty,
                  let suffix = text[..<marker.lowerBound].range(of: "//", options: .backwards) else { return nil }
            let code = String(text[..<suffix.lowerBound])
            return code.trimmingCharacters(in: .whitespaces).isEmpty ? nil : code
        }

        private func inspectBlock(_ comment: String, at position: AbsolutePosition) {
            guard lineIndex.isStandaloneComment(at: position), comment.hasPrefix("/*"), comment.hasSuffix("*/"),
                  comment.utf8.prefix(8197).count <= 8196 else { return }
            let raw = String(comment.dropFirst(2).dropLast(2))
            guard !raw.contains("/*"), !raw.contains("*/") else { return }
            let rawLines = raw.replacingOccurrences(of: "\r\n", with: "\n")
                .components(separatedBy: .newlines)
            let normalized = rawLines.compactMap(normalizedBlockLine)
            guard normalized.count == rawLines.count else { return }
            let lines = normalized
            guard let content = lines.first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })?
                .trimmingCharacters(in: .whitespaces),
                let index = comment.range(of: content)?.lowerBound else { return }
            let first = position.advanced(by: comment[..<index].utf8.count)
            let line = locationConverter.location(for: first).line
            report(source: lines.joined(separator: "\n"), first: first, line: line, lineCount: lines.count)
        }

        private func normalizedBlockLine(_ line: String) -> String? {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("*") else { return line }
            if trimmed == "*" { return "" }
            guard trimmed.hasPrefix("* ") || trimmed.hasPrefix("*\t") else { return nil }
            let content = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
            let unambiguous = ["let ", "var ", "func ", "struct ", "class ", "enum ", "case ", "typealias ", "import "]
            guard content == "}" || unambiguous.contains(where: content.hasPrefix) else { return nil }
            return content
        }

        private func report(_ group: [CommentLine]) {
            guard (2...40).contains(group.count),
                  let first = group.first(where: { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }) else {
                return
            }
            report(source: group.map(\.text).joined(separator: "\n"), first: first.position,
                   line: first.line, lineCount: group.count)
        }

        private func report(source: String, first: AbsolutePosition, line: Int, lineCount: Int) {
            guard (1...40).contains(lineCount) else { return }
            guard source.utf8.count <= 8192,
                  !(1...3).contains(where: { contextMarkerLines.contains(line - $0) }) else { return }
            let candidate = SwiftLintFile(contents: source)
            let tree = candidate.syntaxTree
            let literalLines = CommentedOutCodeGroupLimits.literalLineIndexes(in: source, tree: tree)
            let markerText = source.components(separatedBy: "\n").enumerated()
                .filter { !literalLines.contains($0.offset) }.map(\.element).joined(separator: "\n")
            guard !hasContextMarker(markerText), !hasTaskMarker(markerText) else { return }
            guard !tree.hasError, candidate.parserDiagnostics.isEmpty, !containsExcludedSyntax(Syntax(tree)),
                  !tree.tokens(viewMode: .sourceAccurate).contains(where: {
                      $0.leadingTrivia.containsComments || $0.trailingTrivia.containsComments
                  }) else { return }
            let items = tree.statements
            let multiple = items.count >= 2 && items.allSatisfy(isSupportedItem)
            let singleBlock = items.count == 1 && items.first.map(hasSupportedBody) == true
            guard multiple || singleBlock else { return }
            violations.append(first)
        }

        private func containsExcludedSyntax(_ node: Syntax) -> Bool {
            if node.is(IfConfigDeclSyntax.self) || node.is(PoundSourceLocationSyntax.self) ||
                node.is(MacroExpansionExprSyntax.self) || node.is(MacroExpansionDeclSyntax.self) { return true }
            return node.children(viewMode: .sourceAccurate).contains(where: containsExcludedSyntax)
        }

        private func hasSupportedBody(_ item: CodeBlockItemSyntax) -> Bool {
            let itemNode = Syntax(item.item)
            let node = itemNode.as(ExpressionStmtSyntax.self).map { Syntax($0.expression) } ?? itemNode
            if let members = node.as(StructDeclSyntax.self)?.memberBlock.members ??
                node.as(ClassDeclSyntax.self)?.memberBlock.members ??
                node.as(EnumDeclSyntax.self)?.memberBlock.members {
                return members.count >= 2 && members.allSatisfy { member in
                    let declaration = member.decl
                    return declaration.is(VariableDeclSyntax.self) || declaration.is(FunctionDeclSyntax.self) ||
                        declaration.is(InitializerDeclSyntax.self) || declaration.is(TypeAliasDeclSyntax.self) ||
                        declaration.is(StructDeclSyntax.self) || declaration.is(ClassDeclSyntax.self) ||
                        declaration.is(EnumDeclSyntax.self) || declaration.is(EnumCaseDeclSyntax.self)
                }
            }
            let firstBody: CodeBlockSyntax? = node.as(FunctionDeclSyntax.self)?.body ??
                node.as(IfExprSyntax.self)?.body ?? node.as(ForStmtSyntax.self)?.body
            let secondBody: CodeBlockSyntax? = node.as(WhileStmtSyntax.self)?.body ??
                node.as(RepeatStmtSyntax.self)?.body ?? node.as(DoStmtSyntax.self)?.body
            let body = firstBody ?? secondBody
            guard let statements = body?.statements else { return false }
            return statements.count >= 2 && statements.allSatisfy(isSupportedItem)
        }

        private func isSupportedItem(_ item: CodeBlockItemSyntax) -> Bool {
            let itemNode = Syntax(item.item)
            let node = itemNode.as(ExpressionStmtSyntax.self).map { Syntax($0.expression) } ?? itemNode
            if node.is(VariableDeclSyntax.self) || node.is(FunctionDeclSyntax.self) ||
                node.is(TypeAliasDeclSyntax.self) || node.is(ImportDeclSyntax.self) ||
                node.is(StructDeclSyntax.self) || node.is(ClassDeclSyntax.self) || node.is(EnumDeclSyntax.self) ||
                node.is(ReturnStmtSyntax.self) || node.is(ThrowStmtSyntax.self) || node.is(GuardStmtSyntax.self) ||
                node.is(ForStmtSyntax.self) || node.is(WhileStmtSyntax.self) || node.is(RepeatStmtSyntax.self) ||
                node.is(IfExprSyntax.self) || node.is(SwitchExprSyntax.self) ||
                node.is(FunctionCallExprSyntax.self) { return true }
            guard let sequence = node.as(SequenceExprSyntax.self) else { return false }
            return sequence.elements.contains { $0.is(AssignmentExprSyntax.self) }
        }
    }
}
