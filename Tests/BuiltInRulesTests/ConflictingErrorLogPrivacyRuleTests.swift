#if os(macOS)
import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct ConflictingErrorLogPrivacyRuleTests {
    @Test
    func detectsThePublicFieldBesideTheHashedErrorDescription() throws {
        let config = try #require(makeConfig(nil, ConflictingErrorLogPrivacyRule.identifier))
        let file = Example(code: #"""
            import Foundation
            import OSLog
            func attempt(_ logger: Logger, _ work: () throws -> Void) -> Bool {
                do { try work(); return true } catch let failure {
                    let reason = failure.localizedDescription
                    logger.fault("Reason: \(reason, privacy: .private(mask: .hash)), copy: \(reason, privacy: .public)")
                    return false
                }
            }
            """#)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == 1)
    }

    @Test
    func doesNotTreatAnUnrelatedMemberAsACopy() throws {
        let config = try #require(makeConfig(nil, ConflictingErrorLogPrivacyRule.identifier))
        let file = Example(code: #"""
            import Foundation
            import OSLog
            extension String { var publicCode: String { self } }
            func recover(_ logger: Logger, _ work: () throws -> Void) {
                do { try work() } catch {
                    let detail = error.localizedDescription
                    logger.error("\(detail, privacy: .private); \(detail.publicCode, privacy: .public)")
                }
            }
            """#)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test(.enabled(if: !Request.disableSourceKit))
    func checksOnlySelectedHandledErrorLogs() throws {
        let path = URL.cwd.appending(path: "HandledLog.swift")
        let source = #"""
            import Foundation
            import OSLog
            func selected(_ logger: Logger, _ work: () throws -> Void) {
                do { try work() } catch { logger.error("Failed") }
                do { try work() } catch { logger.error("\(error.localizedDescription, privacy: .public)") }
                do { try work() } catch { logger.error("\(error.localizedDescription, privacy: .private)") }
                do { try work() } catch {
                    let detail = error.localizedDescription
                    logger.error("\(detail, privacy: .private(mask: .hash))")
                }
                do { try work() } catch {
                    let detail = error.localizedDescription
                    logger.error("\(detail, privacy: .private), \(detail, privacy: .public)")
                }
                do { try work() } catch {
                    logger.error("\(error.localizedDescription, privacy: .private); code: \(42, privacy: .public)")
                }
                do { try work() } catch {
                    logger.error("\(error.localizedDescription, privacy: .public); \(String(42))")
                }
                do { try work() } catch { logger.error("\(String(42))") }
                do { try work() } catch { }
            }
            func selectedRethrow(_ logger: Logger, _ work: () throws -> Void) throws {
                do { try work() } catch { logger.error("Failed"); throw error }
            }
            func boundary(_ logger: Logger, _ work: () throws -> Void) {
                do { try work() } catch { logger.error("Failed") }
            }
            """#
        try source.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let arguments = ["-module-name", "App", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        func usr(_ name: String) throws -> String {
            let range = try #require(source.range(of: "func " + name))
            let offset = source.utf8.distance(from: source.utf8.startIndex,
                                              to: range.lowerBound.samePosition(in: source.utf8)!) + 5
            let request = Request.cursorInfoWithoutSymbolGraph(file: path.filepath, offset: ByteCount(offset),
                                                               arguments: arguments)
            let info = try request.sendIfNotDisabled()
            return try #require(info["key.usr"] as? String)
        }
        let rule = try ConflictingErrorLogPrivacyRule(configuration: [
            "handled_error_function_usrs": [try usr("selected"), try usr("selectedRethrow")],
        ])
        let findings = rule.validate(file: file, compilerArguments: arguments)
        #expect(findings.compactMap(\.location.line).sorted() == [4, 5, 13, 19])
        #expect(findings.contains { $0.reason == "Include the caught error privately in this log message" })
        #expect(findings.contains {
            $0.reason == "Log the caught error description privately instead of exposing it publicly"
        })
        #expect(throws: Issue.invalidConfiguration(ruleID: ConflictingErrorLogPrivacyRule.identifier)) {
            try ConflictingErrorLogPrivacyRule(configuration: ["handled_error_function_usrs": ["selected"]])
        }
        #expect(ConflictingErrorLogPrivacyRule().validate(file: file, compilerArguments: arguments)
            .compactMap(\.location.line) == [13])
    }
}
#endif
