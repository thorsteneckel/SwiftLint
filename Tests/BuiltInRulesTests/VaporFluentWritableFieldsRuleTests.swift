import Foundation
import SwiftSyntax
import Testing

@testable import SwiftLintBuiltInRules
@testable import SwiftLintCore

struct VaporFluentWritableFieldsRuleTests {
    @Test
    func recognizesOnlyAdjacentSameBinding() {
        let source = """
            func direct(_ req: Request) async throws {
                let model = try req.content.decode(User.self)
                try await model.save(on: req.db)
            }
            func overridden(_ req: Request) async throws {
                let model = try req.content.decode(User.self)
                model.role = "user"
                try await model.save(on: req.db)
            }
            func another(_ req: Request, _ other: User) async throws {
                let model = try req.content.decode(User.self)
                try await other.save(on: req.db)
            }
            func route(_ app: Application) {
                app.post("users") { req in
                    let model = try req.content.decode(User.self)
                    try await model.save(on: req.db)
                }
            }
            func partial(_ req: Request) async throws {
                let model = try req.content.decode(User.self)
                model.role = "user"
                try await model.save(on: req.db)
            }
            func sideEffect(_ req: Request) async throws {
                let model = try req.content.decode(User.self)
                try await model.save(on: sanitizeAndReturnDB(model))
            }
            func unreachable(_ req: Request) async throws {
                if false {
                    let model = try req.content.decode(User.self)
                    try await model.save(on: req.db)
                }
            }
            func unreachableClosure(_ app: Application) {
                if false {
                    app.post("users") { req in
                        let model = try req.content.decode(User.self)
                        try await model.save(on: req.db)
                    }
                }
            }
            func unknownAssignment(_ req: Request) async throws {
                let model = try req.content.decode(User.self)
                model.name = transform(model)
                try await model.save(on: req.db)
            }
            func onlyDecode(_ req: Request) throws {
                let model = try req.content.decode(User.self)
                print(model)
            }
            """
        let visitor = VaporFluentDirectFlowVisitor(viewMode: .sourceAccurate)
        visitor.walk(SwiftLintFile(contents: source).syntaxTree)
        #expect(visitor.candidates.count == 4)
    }

    @Test
    func nestedFunctionsInConstantBranches() {
        let source = """
            func outer(_ req: Request) {
                if false {
                    func dead() async throws {
                        let model = try req.content.decode(User.self)
                        try await model.save(on: req.db)
                    }
                }
                if true {} else {
                    func alsoDead() async throws {
                        let model = try req.content.decode(User.self)
                        try await model.save(on: req.db)
                    }
                }
                if false {} else {
                    func live() async throws {
                        let model = try req.content.decode(User.self)
                        try await model.save(on: req.db)
                    }
                }
                func independent() async throws {
                    let model = try req.content.decode(User.self)
                    try await model.save(on: req.db)
                }
            }
            """
        let visitor = VaporFluentDirectFlowVisitor(viewMode: .sourceAccurate)
        visitor.walk(SwiftLintFile(contents: source).syntaxTree)
        #expect(visitor.candidates.count == 2)
    }

    @Test
    func conditionalCompilationAndIndependentHandlers() {
        let source = """
            func first(_ req: Request) async throws {
                #if false
                let model = try req.content.decode(User.self)
                try await model.save(on: req.db)
                #endif
            }
            func outer(_ req: Request) {
                #if false
                func nestedInactive() async throws {
                    let model = try req.content.decode(User.self)
                    try await model.save(on: req.db)
                }
                #endif
                #if FEATURE
                func nestedConditional() async throws {
                    let model = try req.content.decode(User.self)
                    try await model.save(on: req.db)
                }
                #endif
            }
            #if false
            func inactive(_ req: Request) async throws {
                let model = try req.content.decode(User.self)
                try await model.save(on: req.db)
            }
            #endif
            #if FEATURE
            func conditional(_ req: Request) async throws {
                let model = try req.content.decode(User.self)
                try await model.save(on: req.db)
            }
            #endif
            func second(_ req: Request) async throws {
                let model = try req.content.decode(User.self)
                try await model.save(on: req.db)
            }
            func third(_ req: Request) async throws {
                let model = try req.content.decode(User.self)
                try await model.save(on: req.db)
            }
            """
        let visitor = VaporFluentDirectFlowVisitor(viewMode: .sourceAccurate)
        visitor.walk(SwiftLintFile(contents: source).syntaxTree)
        #expect(visitor.candidates.count == 2)
    }

    @Test
    func distinctShadowedRequestsAreNotTheSameBinding() throws {
        let source = """
            func f(_ req: Request, _ other: Request) {
                print(req)
                do { let req = other; print(req) }
                print(req)
            }
            """
        final class References: SyntaxVisitor {
            var values: [DeclReferenceExprSyntax] = []

            override func visitPost(_ node: DeclReferenceExprSyntax) {
                if node.baseName.text == "req" {
                    values.append(node)
                }
            }
        }
        let references = References(viewMode: .sourceAccurate)
        references.walk(SwiftLintFile(contents: source).syntaxTree)
        #expect(references.values.count == 3)
        let first = try #require(references.values.first)
        let shadowed = try #require(references.values.dropFirst().first)
        let last = try #require(references.values.last)
        let visitor = VaporFluentDirectFlowVisitor(viewMode: .sourceAccurate)
        #expect(!visitor.sameDeclaration(first, shadowed))
        #expect(visitor.sameDeclaration(first, last))
    }

    @Test
    func noCompilerArgumentsIsUnverified() throws {
        let rule = try VaporFluentWritableFieldsRule(configuration: [
            "model_usr": "model",
            "request_content_usr": "content",
            "decode_usr": "decode",
            "save_usr": "save",
            "request_database_usr": "database",
            "decoded_fields_after_hooks": ["role"],
            "allowed_fields": [],
        ])
        let file = SwiftLintFile(
            contents: "let model = try req.content.decode(User.self)\ntry await model.save(on: req.db)"
        )
        #expect(rule.validate(file: file, compilerArguments: []).isEmpty)
    }

    @Test
    func saveMiddlewareDoesNotChangeThePreSaveCandidate() {
        let source = """
            struct ResetMiddleware {
                func create(_ model: User) { model.role = "user" }
            }
            func direct(_ req: Request) async throws {
                let model = try req.content.decode(User.self)
                try await model.save(on: req.db)
            }
            func mapped(_ req: Request) async throws {
                let input = try req.content.decode(UserInput.self)
                let model = User()
                model.role = "user"
                try await model.save(on: req.db)
            }
            """
        let visitor = VaporFluentDirectFlowVisitor(viewMode: .sourceAccurate)
        visitor.walk(SwiftLintFile(contents: source).syntaxTree)
        #expect(visitor.candidates.count == 1)
    }

    @Test
    func inventoryRejectsLocalDecoderAndHookDeclarations() {
        let source = """
            final class Plain { @Field(key: "name") var name: String }
            final class Custom { init(from decoder: Decoder) throws {} }
            final class Hook { func afterDecode() throws {} }
            extension Plain { func afterDecode() throws {} }
            """
        let visitor = FluentFieldInventoryVisitor(viewMode: .sourceAccurate)
        visitor.walk(SwiftLintFile(contents: source).syntaxTree)
        #expect(visitor.models.map(\.hasOverride) == [false, true, true])
        #expect(visitor.models.first?.fields.map(\.name) == ["name"])
        #expect(visitor.overrides.count == 1)
    }

    @Test
    func bulkCandidateRequiresFixedDenylistAndDirectChain() {
        let source = """
            func bulk(_ req: Request) async throws {
                let data = try req.content.decode([String: String].self)
                let writable = data.filter { $0.key != "role" }
                let pairs = writable.map { (FieldKey.string($0.key), DatabaseQuery.Value.bind($0.value)) }
                let values = Dictionary(uniqueKeysWithValues: pairs)
                try await User.query(on: req.db).set(values).update()
            }
            """
        func candidates(_ input: String) -> [VaporFluentBulkDenylistVisitor.Candidate] {
            let visitor = VaporFluentBulkDenylistVisitor(viewMode: .sourceAccurate)
            visitor.walk(SwiftLintFile(contents: input).syntaxTree)
            return visitor.candidates
        }
        let route = source.replacingOccurrences(of: "func bulk(_ req: Request) async throws {",
                                                with: "func register() { app.post(\"bulk\") { req in")
            .replacingOccurrences(of: "try await User.query(on: req.db).set(values).update()",
                                  with: "try await User.query(on: req.db).set(values).update()\nreturn .ok") + "}"

        #expect(candidates(route).map(\.excludedKey) == ["role"])
        #expect(candidates(route.replacingOccurrences(of: "app.post", with: "if false { app.post") + "}").isEmpty)
        #expect(candidates(route.replacingOccurrences(of: "app.post", with: "return; app.post")).isEmpty)
        #expect(candidates(route.replacingOccurrences(of: "app.post", with: "app.other")).isEmpty)
        #expect(candidates(route.replacingOccurrences(of: "!=", with: "==")).isEmpty)
        #expect(candidates(source).map(\.excludedKey) == ["role"])
        #expect(candidates("#if false\n" + source + "\n#endif").isEmpty)
        #expect(candidates("#if FEATURE\n" + source + "\n#endif").isEmpty)
        #expect(candidates("func outer() {\n#if FEATURE\n" + source + "\n#endif\n}").isEmpty)
        #expect(candidates("#if FEATURE\n" + route + "\n#endif").isEmpty)
        #expect(candidates("func outer() { if false { " + source + " } }").isEmpty)
        #expect(candidates("func outer() { if false { " + route + " } }").isEmpty)
        #expect(candidates("func outer() { if true {} else { " + source + " } }").isEmpty)
        #expect(candidates("func outer() { if false {} else { " + source + " } }").count == 1)
        #expect(candidates("func outer() { if true {} else { if condition { " + source + " } } }").isEmpty)
        #expect(candidates("func outer() { if false {} else { if condition { " + source + " } } }").count == 1)
        #expect(candidates("func outer() { if condition { " + source + " } }").count == 1)
        #expect(candidates(source.replacingOccurrences(of: "!=", with: "==")).isEmpty)
        // A mismatched binding is left to the SourceKit identity check.
        #expect(candidates(source.replacingOccurrences(of: "set(values)", with: "set(other)")).count == 1)
    }
}
