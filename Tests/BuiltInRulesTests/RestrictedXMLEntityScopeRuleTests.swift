import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RestrictedXMLEntityScopeRuleTests {
    #if os(macOS)
        @Test
        func distinguishesDataAndURLPoliciesAtTheParseCall() throws {
            let config = try #require(makeConfig([
                "severity": "error",
                "untrusted_inputs": ["main.read(_:local:).payload", "main.readURL(_:).url"],
            ], "restricted_xml_entity_scope"))
            let source = #"""
                import Foundation
                func read(_ payload: Data, local: Data) -> Bool {
                    let copy = payload
                    let parser = XMLParser(data: copy)
                    let enabled = true
                    parser.shouldResolveExternalEntities = enabled
                    let policy = XMLParser.ExternalEntityResolvingPolicy.noNetwork
                    parser.externalEntityResolvingPolicy = policy
                    return parser.parse()
                }
                func readURL(_ url: URL) -> Bool {
                    guard let parser = XMLParser(contentsOf: url) else { return false }
                    parser.externalEntityResolvingPolicy = .sameOriginOnly
                    parser.shouldResolveExternalEntities = true
                    return parser.parse()
                }
                """#
            let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(findings.compactMap(\.location.line).sorted() == [9, 15])
            #expect(findings.allSatisfy { $0.severity == .error })
        }

        @Test
        func leavesRestrictedDisabledAndTrustedInputsAlone() throws {
            let config = try #require(makeConfig(["untrusted_inputs": ["main.read(_:local:).payload"]],
                                                 "restricted_xml_entity_scope"))
            let source = #"""
                import Foundation
                func read(_ payload: Data, local: Data) {
                    let listed = XMLParser(data: payload)
                    listed.externalEntityResolvingPolicy = .noNetwork
                    listed.shouldResolveExternalEntities = true
                    listed.allowedExternalEntityURLs = []
                    _ = listed.parse()
                    let disabled = XMLParser(data: payload)
                    disabled.externalEntityResolvingPolicy = .noNetwork
                    disabled.shouldResolveExternalEntities = true
                    disabled.shouldResolveExternalEntities = false
                    _ = disabled.parse()
                    let known = XMLParser(data: local)
                    known.externalEntityResolvingPolicy = .noNetwork
                    known.shouldResolveExternalEntities = true
                    _ = known.parse()
                    let noDocumentURL = XMLParser(data: payload)
                    noDocumentURL.externalEntityResolvingPolicy = .sameOriginOnly
                    noDocumentURL.shouldResolveExternalEntities = true
                    _ = noDocumentURL.parse()
                    let unrestricted = XMLParser(data: payload)
                    unrestricted.externalEntityResolvingPolicy = .always
                    unrestricted.shouldResolveExternalEntities = true
                    _ = unrestricted.parse()
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }

        @Test
        func requiresTheSameParserWithKnownFinalConfiguration() throws {
            let inputs = ["untrusted_inputs": ["main.read(_:delegate:).input"]]
            let config = try #require(makeConfig(inputs, "restricted_xml_entity_scope"))
            let source = #"""
                import Foundation
                func read(_ input: Data, delegate: XMLParserDelegate) -> Bool {
                    let delegated = XMLParser(data: input)
                    delegated.externalEntityResolvingPolicy = .noNetwork
                    delegated.shouldResolveExternalEntities = true
                    delegated.delegate = delegate
                    _ = delegated.parse()
                    let shared = XMLParser(data: input)
                    shared.externalEntityResolvingPolicy = .noNetwork
                    shared.shouldResolveExternalEntities = true
                    alter(shared)
                    return shared.parse()
                }
                func alter(_ parser: XMLParser) { parser.shouldResolveExternalEntities = false }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }
    #endif
}
