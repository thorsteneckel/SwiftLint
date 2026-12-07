import Foundation
import SourceKittenFramework
import SwiftLintCore
import TestHelpers
import SwiftParser
import SwiftSyntax
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered, .sourceKitRequestsWithoutRule)
struct VaporErrorDisclosureRuleTests {
    @Test
    func directResponseCandidate() {
        let source = """
            func configure(_ app: Application) {
                app.middleware.use(ErrorMiddleware { request, error in
                    return Response(body: .init(string: String(reflecting: error)))
                })
            }
            """
        let visitor = VaporErrorDisclosureVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: source))
        #expect(visitor.candidates.count == 1)
    }

    @Test
    func candidateDoesNotProveSetupIsCalled() {
        let source = """
            func unusedSetup(_ app: Application) {
                app.middleware.use(ErrorMiddleware { request, error in
                    Response(body: .init(string: String(reflecting: error)))
                })
            }
            """
        let visitor = VaporErrorDisclosureVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: source))
        #expect(visitor.candidates.count == 1)
    }

    @Test(arguments: [
        "app.middleware.use(ErrorMiddleware.default(environment: app.environment))",
        "app.middleware.use(ErrorMiddleware { req, error in logger.error(String(reflecting: error)); return Response() })",
        "app.middleware.use(ErrorMiddleware { req, error in Response(body: .init(string: \"public\")) })",
        "if isDevelopment { app.middleware.use(ErrorMiddleware { req, error in Response(body: .init(string: String(reflecting: error))) }) }",
        "guard isEnabled else { return }; app.middleware.use(ErrorMiddleware { req, error in Response(body: .init(string: String(reflecting: error))) })",
        "return; app.middleware.use(ErrorMiddleware { req, error in Response(body: .init(string: String(reflecting: error))) })",
        "app.middleware.use(ErrorMiddleware { req, error in if isDevelopment { return Response(body: .init(string: String(reflecting: error))) }; return Response() })",
    ])
    func ignoresUnprovenFlows(statement: String) {
        let visitor = VaporErrorDisclosureVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: "func configure() { \(statement) }"))
        #expect(visitor.candidates.isEmpty)
    }
    @Test
    func checksRealStringOverloadAndRejectsOtherMiddleware() throws {
        let source = """
            struct Response { struct Body { init(string: String) {} }; init(body: Body) {} }
            struct ErrorMiddleware { init(_ f: (Int, any Error) -> Response) {} }
            struct Middlewares { func use(_ m: ErrorMiddleware) {} }
            struct Application { var middleware: Middlewares }
            func configure(_ app: Application) {
                app.middleware.use(ErrorMiddleware { req, error in
                    Response(body: .init(string: String(reflecting: error)))
                })
            }
            """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".swift")
        defer { try? FileManager.default.removeItem(at: url) }
        try source.write(to: url, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: url, isTestFile: true))
        let arguments = [url.path]
        func cursor(_ needle: String) throws -> [String: any SourceKitRepresentable] {
            let range = try #require(source.range(of: needle))
            return try Request.cursorInfoWithoutSymbolGraph(
                file: url.path, offset: ByteCount(source[..<range.lowerBound].utf8.count), arguments: arguments
            ).sendIfNotDisabled()
        }
        let reflected = try cursor("String(reflecting:")
        #expect(VaporErrorDisclosureRule.isStandardReflectingInitializer(reflected))
        let registration = try cursor("configure(")
        let error = try cursor("error in")
        let registrationUSR = try #require(registration["key.usr"] as? String)
        let errorUSR = try #require(error["key.usr"] as? String)
        var rule = VaporErrorDisclosureRule()
        try rule.configuration.apply(configuration: ["production_registration_usrs": [registrationUSR],
                                                     "error_parameter_usrs": [errorUSR]])
        #expect(rule.validate(file: file, compilerArguments: arguments).isEmpty)
    }

    @Test
    func rejectsNonVaporExtensions() {
        let local: [String: any SourceKitRepresentable] = [
            "key.modulename": "Local", "key.usr": "s:5Vapor10MiddlewareV5LocalE3useyyF",
        ]
        let unrelated: [String: any SourceKitRepresentable] = [
            "key.modulename": "Vapor", "key.usr": "s:5Other5VaporV3useyyF",
        ]
        #expect(!VaporErrorDisclosureRule.belongsToVapor(local, symbol: "use"))
        #expect(!VaporErrorDisclosureRule.belongsToVapor(unrelated, symbol: "use"))
    }

    #if os(macOS)
    @Test(.temporaryDirectory, .enabled(if: ProcessInfo.processInfo.environment["SWIFTLINT_VAPOR_FLUENT_SWIFTC_ARGS"] != nil))
    func checksRealVaporRegistrationAndErrorResponse() throws {
        let flags = try #require(ProcessInfo.processInfo.environment["SWIFTLINT_VAPOR_FLUENT_SWIFTC_ARGS"])
        let moduleArguments = try JSONDecoder().decode([String].self, from: Data(flags.utf8))
        let directory = URL.cwd
        let path = directory.appending(path: "VaporErrorDisclosureFixture.swift")
        let source = """
            import Vapor
            func configure(_ app: Application) {
                app.middleware.use(ErrorMiddleware { request, error in
                    Response(body: .init(string: String(reflecting: error)))
                })
            }
            func developmentOnly(_ app: Application, _ isDevelopment: Bool) {
                if isDevelopment {
                    app.middleware.use(ErrorMiddleware { request, error in
                        Response(body: .init(string: String(reflecting: error)))
                    })
                }
            }
            func standard(_ app: Application) {
                app.middleware.use(ErrorMiddleware.default(environment: app.environment))
                app.middleware.use(ErrorMiddleware { request, error in
                    request.logger.report(error: error)
                    return Response(body: .init(string: "An error occurred"))
                })
            }
            """
        try source.write(to: path, atomically: true, encoding: .utf8)
        let arguments = moduleArguments + ["-module-name", "VaporErrorDisclosureFixture", "-module-cache-path",
                                           directory.appending(path: "ModuleCache").path, path.path]
        let compiler = Process()
        compiler.executableURL = URL(filePath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-typecheck"] + arguments
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)
        func cursor(_ needle: String) throws -> [String: any SourceKitRepresentable] {
            let range = try #require(source.range(of: needle))
            return try Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(source[..<range.lowerBound].utf8.count), arguments: arguments
            ).sendIfNotDisabled()
        }
        let registration = try cursor("configure(")
        let error = try cursor("error in")
        let registrationUSR = try #require(registration["key.usr"] as? String)
        let errorUSR = try #require(error["key.usr"] as? String)
        #expect(try cursor("use(ErrorMiddleware")["key.modulename"] as? String == "Vapor")
        #expect(try cursor("ErrorMiddleware { request")["key.modulename"] as? String == "Vapor")
        #expect(try cursor("Response(body:")["key.modulename"] as? String == "Vapor")
        #expect(try cursor("init(string: String")["key.modulename"] as? String == "Vapor")
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        var rule = VaporErrorDisclosureRule()
        try rule.configuration.apply(configuration: ["production_registration_usrs": [registrationUSR],
                                                     "error_parameter_usrs": [errorUSR]])
        let findings = rule.validate(file: file, compilerArguments: arguments)
        #expect(findings.map(\.location.line) == [4])
        #expect(VaporErrorDisclosureRule().validate(file: file, compilerArguments: arguments).isEmpty)
    }
    #endif

}
