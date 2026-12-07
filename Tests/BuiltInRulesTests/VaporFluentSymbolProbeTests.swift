import Foundation
import SourceKittenFramework
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules
@testable import SwiftLintCore

/// Set SWIFTLINT_VAPOR_FLUENT_SWIFTC_ARGS to a JSON string array of compiler flags
/// for real, prebuilt Vapor and Fluent modules (including every transitive module).
@Suite(.rulesRegistered, .sourceKitRequestsWithoutRule)
struct VaporFluentSymbolProbeTests {
    #if os(macOS)
    // Keep the real-module symbol and finding checks on the same fixture.
    // swiftlint:disable function_body_length
    @Test(.temporaryDirectory,
          .enabled(if: ProcessInfo.processInfo.environment["SWIFTLINT_VAPOR_FLUENT_SWIFTC_ARGS"] != nil))
    func realDecodeAndSaveSymbols() throws {
        let rawArguments = try #require(ProcessInfo.processInfo.environment["SWIFTLINT_VAPOR_FLUENT_SWIFTC_ARGS"])
        let argumentsData = try #require(rawArguments.data(using: .utf8))
        let moduleArguments = try JSONDecoder().decode([String].self, from: argumentsData)
        let directory = URL.cwd
        let path = directory.appending(path: "VaporFluentProbe.swift")
        let source = """
            import Foundation
            import Vapor
            import Fluent

            final class User: Model, Content, @unchecked Sendable {
                static let schema = "users"
                @ID(key: .id) var id: UUID?
                @Field(key: "name") var name: String
                @OptionalField(key: "nickname") var nickname: String?
                @Field(key: "role") var role: String
                @Field(key: "owner") var owner: String
                @Field(key: "elevated") var elevated: String
                @Field(key: "new_flag") var newFlag: Bool
                init() {}
                func afterDecode() throws { role = "user" }
            }
            final class RenamedUser: Model, Content, @unchecked Sendable {
                static let schema = "renamed_users"
                @ID(key: .id) var id: UUID?
                @Field(key: "name") var name: String
                @Field(key: "owner") var owner: String
                @Field(key: "new_flag") var newFlag: Bool
                enum CodingKeys: String, CodingKey {
                    case id
                    case name = "display_name"
                    case owner = "owner_id"
                    case newFlag
                }
                init() {}
            }
            struct UserInput: Content {
                let name: String
                enum CodingKeys: String, CodingKey { case name = "display_name" }
            }

            struct ForeignQuery {
                func set(_ values: [FieldKey: DatabaseQuery.Value]) -> ForeignQuery { self }
                func update() async throws {}
            }
            struct ForeignModel {
                static func query(on db: any Database) -> ForeignQuery { ForeignQuery() }
            }
            func bulk(_ req: Request) async throws {
                let data = try req.content.decode([String: String].self)
                let writable = data.filter { $0.key != "role" }
                let pairs = writable.map { (FieldKey.string($0.key), DatabaseQuery.Value.bind($0.value)) }
                let values = Dictionary(uniqueKeysWithValues: pairs)
                try await User.query(on: req.db).set(values).update()
            }
            func bulkAllowlist(_ req: Request) async throws {
                let data = try req.content.decode([String: String].self)
                let writable = data.filter { $0.key == "name" }
                let pairs = writable.map { (FieldKey.string($0.key), DatabaseQuery.Value.bind($0.value)) }
                let values = Dictionary(uniqueKeysWithValues: pairs)
                try await User.query(on: req.db).set(values).update()
            }
            func bulkForeign(_ req: Request) async throws {
                let data = try req.content.decode([String: String].self)
                let writable = data.filter { $0.key != "role" }
                let pairs = writable.map { (FieldKey.string($0.key), DatabaseQuery.Value.bind($0.value)) }
                let values = Dictionary(uniqueKeysWithValues: pairs)
                try await ForeignModel.query(on: req.db).set(values).update()
            }
            func bulkRoutes(_ app: Application) {
                app.post("bulk") { req async throws -> HTTPStatus in
                    let data = try req.content.decode([String: String].self)
                    let writable = data.filter { $0.key != "role" }
                    let pairs = writable.map { (FieldKey.string($0.key), DatabaseQuery.Value.bind($0.value)) }
                    let values = Dictionary(uniqueKeysWithValues: pairs)
                    try await User.query(on: req.db).set(values).update()
                    return .ok
                }
            }
            struct FakeRouter {
                func post(_ path: String, use: @escaping (Request) async throws -> HTTPStatus) {}
            }
            func fakeRoutes(_ fake: FakeRouter) {
                fake.post("fake") { req async throws -> HTTPStatus in
                    let data = try req.content.decode([String: String].self)
                    let writable = data.filter { $0.key != "role" }
                    let pairs = writable.map { (FieldKey.string($0.key), DatabaseQuery.Value.bind($0.value)) }
                    let values = Dictionary(uniqueKeysWithValues: pairs)
                    try await User.query(on: req.db).set(values).update()
                    return .ok
                }
            }
            func conditionalRoutes(_ app: Application) {
                if false {
                    app.post("dead") { req async throws -> HTTPStatus in
                        let data = try req.content.decode([String: String].self)
                        let writable = data.filter { $0.key != "role" }
                        let pairs = writable.map { (FieldKey.string($0.key), DatabaseQuery.Value.bind($0.value)) }
                        let values = Dictionary(uniqueKeysWithValues: pairs)
                        try await User.query(on: req.db).set(values).update()
                        return .ok
                    }
                }
            }
            func unreachableNested(_ app: Application) {
                if false {
                    func bulk(_ req: Request) async throws {
                        let data = try req.content.decode([String: String].self)
                        let writable = data.filter { $0.key != "role" }
                        let pairs = writable.map { (FieldKey.string($0.key), DatabaseQuery.Value.bind($0.value)) }
                        let values = Dictionary(uniqueKeysWithValues: pairs)
                        try await User.query(on: req.db).set(values).update()
                    }
                    func register() {
                        app.post("nested-dead") { req async throws -> HTTPStatus in
                            let data = try req.content.decode([String: String].self)
                            let writable = data.filter { $0.key != "role" }
                            let pairs = writable.map { (FieldKey.string($0.key), DatabaseQuery.Value.bind($0.value)) }
                            let values = Dictionary(uniqueKeysWithValues: pairs)
                            try await User.query(on: req.db).set(values).update()
                            return .ok
                        }
                    }
                }
            }
            func renamed(_ req: Request) async throws {
                let model = try req.content.decode(RenamedUser.self)
                try await model.save(on: req.db)
            }
            func direct(_ req: Request) async throws {
                let model = try req.content.decode(User.self)
                try await model.save(on: req.db)
            }
            func overridden(_ req: Request) async throws {
                let model = try req.content.decode(User.self)
                model.owner = "server"
                try await model.save(on: req.db)
            }
            func overrideAll(_ req: Request) async throws {
                let model = try req.content.decode(User.self)
                model.owner = "server"
                model.elevated = "no"
                try await model.save(on: req.db)
            }
            func denylistMapping(_ req: Request) async throws {
                let model = try req.content.decode(User.self)
                model.owner = "server"
                model.elevated = "no"
                try await model.save(on: req.db)
            }
            func conditional(_ req: Request) async throws {
                #if false
                let model = try req.content.decode(User.self)
                try await model.save(on: req.db)
                #endif
            }
            func secondHandler(_ req: Request) async throws {
                let model = try req.content.decode(User.self)
                try await model.save(on: req.db)
            }
            func unsafeDatabase(_ req: Request) async throws {
                let model = try req.content.decode(User.self)
                try await model.save(on: sanitizeAndReturnDB(model, req))
            }
            func sanitizeAndReturnDB(_ user: User, _ req: Request) -> any Database {
                user.owner = "server"
                user.elevated = "no"
                return req.db
            }
            func routes(_ app: Application) {
                app.post("users") { req async throws -> HTTPStatus in
                    let model = try req.content.decode(User.self)
                    try await model.save(on: req.db)
                    return .ok
                }
            }
            func mapped(_ req: Request) async throws {
                let input = try req.content.decode(UserInput.self)
                let model = User()
                model.name = input.name
                model.role = "user"
                try await model.save(on: req.db)
            }
            """
        try source.write(to: path, atomically: true, encoding: .utf8)
        let cache = directory.appending(path: "ModuleCache").path
        let arguments = moduleArguments + ["-module-name", "VaporFluentProbe", "-module-cache-path", cache, path.path]
        let compiler = Process()
        compiler.executableURL = URL(filePath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-typecheck"] + arguments
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)

        func cursorInfo(_ needle: String) throws -> [String: any SourceKitRepresentable] {
            let range = try #require(source.range(of: needle))
            return try Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(source[..<range.lowerBound].utf8.count), arguments: arguments
            ).sendIfNotDisabled()
        }
        let decode = try cursorInfo("decode(User.self)")
        let save = try cursorInfo("save(on: req.db)")
        #expect((decode["key.modulename"] as? String)?.hasPrefix("Vapor") == true)
        #expect((save["key.modulename"] as? String)?.hasPrefix("Fluent") == true)
        #expect((decode["key.usr"] as? String)?.isEmpty == false)
        #expect((save["key.usr"] as? String)?.isEmpty == false)
        let content = try cursorInfo("content.decode(User.self)")
        let directDecode = try #require(source.range(of: "decode(User.self)"))
        let modelOffset = source[..<directDecode.lowerBound].utf8.count + "decode(".utf8.count
        let model = try Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(modelOffset), arguments: arguments
        ).sendIfNotDisabled()
        #expect(model["key.name"] as? String == "User")
        let options: [String: Any] = [
            "model_usr": try #require(model["key.usr"] as? String),
            "request_content_usr": try #require(content["key.usr"] as? String),
            "decode_usr": try #require(decode["key.usr"] as? String),
            "save_usr": try #require(save["key.usr"] as? String),
            "request_database_usr": try #require(try cursorInfo("db)")["key.usr"] as? String),
            "safe_override_field_usrs": [
                "owner=" + (try #require(try cursorInfo("owner = \"server\"")["key.usr"] as? String)),
                "elevated=" + (try #require(try cursorInfo("elevated = \"no\"")["key.usr"] as? String)),
            ],
            "decoded_fields_after_hooks": ["name", "owner", "elevated"],
            "allowed_fields": ["name"],
        ]
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let violations = try VaporFluentWritableFieldsRule(configuration: options)
            .validate(file: file, compilerArguments: arguments)
        #expect(violations.count == 4)
        func decodeLine(after marker: String) throws -> Int {
            let start = try #require(source.range(of: marker))
            let decode = try #require(source[start.upperBound...].range(of: "decode("))
            return source[..<decode.lowerBound].filter { $0 == "\n" }.count + 1
        }
        #expect(violations.map(\.location.line) == [
            try decodeLine(after: "func direct"),
            try decodeLine(after: "func overridden"),
            try decodeLine(after: "func secondHandler"),
            try decodeLine(after: "func routes"),
        ])
        #expect(violations.map(\.reason) == [
            "Potentially request-controlled before save: elevated, owner",
            "Potentially request-controlled before save: elevated",
            "Potentially request-controlled before save: elevated, owner",
            "Potentially request-controlled before save: elevated, owner",
        ])
        var bulkOptions = options
        let realPostUSR = try #require(try cursorInfo("post(\"bulk\")")["key.usr"] as? String)
        let fakePostUSR = try #require(try cursorInfo("post(\"fake\")")["key.usr"] as? String)
        bulkOptions["vapor_post_usrs"] = [realPostUSR, fakePostUSR]
        bulkOptions["bulk_database_keys"] = ["name", "role", "new_flag"]
        bulkOptions["bulk_allowed_keys"] = ["name"]
        let bulkFindings = try VaporFluentWritableFieldsRule(configuration: bulkOptions)
            .validate(file: file, compilerArguments: arguments)
        let bulkOnly = bulkFindings.filter { $0.reason.hasPrefix("Potentially request-controlled database keys:") }
        #expect(bulkOnly.count == 2)
        #expect(bulkOnly.allSatisfy { $0.reason == "Potentially request-controlled database keys: new_flag" })
        let bulkStart = try #require(source.range(of: "func bulk("))
        let setRange = try #require(source[bulkStart.upperBound...].range(of: "set(values)"))
        let expectedBulkLocation = Location(
            file: file, byteOffset: ByteCount(source[..<setRange.lowerBound].utf8.count)
        )
        let routeStart = try #require(source.range(of: "func bulkRoutes("))
        let routeSet = try #require(source[routeStart.upperBound...].range(of: "set(values)"))
        let routeLocation = Location(file: file, byteOffset: ByteCount(source[..<routeSet.lowerBound].utf8.count))
        #expect(bulkOnly.map(\.location) == [expectedBulkLocation, routeLocation])
        #expect(!violations.contains { $0.reason.hasPrefix("Potentially request-controlled database keys:") })
        bulkOptions["bulk_allowed_keys"] = ["name", "new_flag"]
        let fullyAllowed = try VaporFluentWritableFieldsRule(configuration: bulkOptions)
            .validate(file: file, compilerArguments: arguments)
        #expect(!fullyAllowed.contains { $0.reason.hasPrefix("Potentially request-controlled database keys:") })
        var optionalField = options
        optionalField["decoded_fields_after_hooks"] = ["name", "owner", "elevated", "nickname"]
        let optionalViolations = try VaporFluentWritableFieldsRule(configuration: optionalField)
            .validate(file: file, compilerArguments: arguments)
        let expandedLines = try [
            decodeLine(after: "func direct"),
            decodeLine(after: "func overridden"),
            decodeLine(after: "func overrideAll"),
            decodeLine(after: "func denylistMapping"),
            decodeLine(after: "func secondHandler"),
            decodeLine(after: "func routes"),
        ]
        #expect(optionalViolations.map(\.location.line) == expandedLines)
        #expect(optionalViolations.map(\.reason) == [
            "Potentially request-controlled before save: elevated, nickname, owner",
            "Potentially request-controlled before save: elevated, nickname",
            "Potentially request-controlled before save: nickname",
            "Potentially request-controlled before save: nickname",
            "Potentially request-controlled before save: elevated, nickname, owner",
            "Potentially request-controlled before save: elevated, nickname, owner",
        ])

        var newField = options
        newField["decoded_fields_after_hooks"] = ["name", "owner", "elevated", "newFlag"]
        let newFieldViolations = try VaporFluentWritableFieldsRule(configuration: newField)
            .validate(file: file, compilerArguments: arguments)
        #expect(newFieldViolations.map(\.location.line) == expandedLines)
        #expect(newFieldViolations.map(\.reason) == [
            "Potentially request-controlled before save: elevated, newFlag, owner",
            "Potentially request-controlled before save: elevated, newFlag",
            "Potentially request-controlled before save: newFlag",
            "Potentially request-controlled before save: newFlag",
            "Potentially request-controlled before save: elevated, newFlag, owner",
            "Potentially request-controlled before save: elevated, newFlag, owner",
        ])
        let denylistLine = try decodeLine(after: "func denylistMapping")
        #expect(!violations.contains { $0.location.line == denylistLine })
        let denylistFinding = try #require(newFieldViolations.first { $0.location.line == denylistLine })
        #expect(denylistFinding.reason == "Potentially request-controlled before save: newFlag")
        var approvedNew = newField
        approvedNew["allowed_fields"] = ["name", "owner", "elevated", "newFlag"]
        #expect(try VaporFluentWritableFieldsRule(configuration: approvedNew)
            .validate(file: file, compilerArguments: arguments).isEmpty)

        var approved = options
        approved["allowed_fields"] = ["name", "owner", "elevated"]
        #expect(try VaporFluentWritableFieldsRule(configuration: approved)
            .validate(file: file, compilerArguments: arguments).isEmpty)

        // This checks a configured Swift property name, not whether Fluent honors CodingKeys.
        var renamed = options
        renamed["model_usr"] = try #require(try cursorInfo("RenamedUser.self)")["key.usr"] as? String)
        renamed["decoded_fields_after_hooks"] = ["name", "owner"]
        let renamedViolations = try VaporFluentWritableFieldsRule(configuration: renamed)
            .validate(file: file, compilerArguments: arguments)
        #expect(renamedViolations.count == 1)
        #expect(renamedViolations.first?.location.line == (try decodeLine(after: "func renamed")))
        #expect(renamedViolations.first?.reason == "Potentially request-controlled before save: owner")
        var automatic = renamed
        automatic["standard_decoder_model_usrs"] = [
            try #require(try cursorInfo("RenamedUser.self)")["key.usr"] as? String),
        ]
        automatic["decoded_fields_after_hooks"] = [] as [String]
        let discovered = try VaporFluentWritableFieldsRule(configuration: automatic)
            .validate(file: file, compilerArguments: arguments)
        #expect(discovered.first?.reason == "Potentially request-controlled before save: newFlag, owner")
        var wrongContract = automatic
        wrongContract["standard_decoder_model_usrs"] = ["not-the-model"]
        #expect(try VaporFluentWritableFieldsRule(configuration: wrongContract)
            .validate(file: file, compilerArguments: arguments).isEmpty)
        var localHook = options
        localHook["standard_decoder_model_usrs"] = [try #require(model["key.usr"] as? String)]
        localHook["decoded_fields_after_hooks"] = [] as [String]
        #expect(try VaporFluentWritableFieldsRule(configuration: localHook)
            .validate(file: file, compilerArguments: arguments).isEmpty)
        var stale = renamed
        stale["decoded_fields_after_hooks"] = ["name"]
        #expect(try VaporFluentWritableFieldsRule(configuration: stale)
            .validate(file: file, compilerArguments: arguments).isEmpty)
    }
    // swiftlint:enable function_body_length
    #endif
}
