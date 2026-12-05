import Foundation
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct XMLResolverResourcePolicyRuleTests {
    #if os(macOS)
        @Test
        func comparesExplicitResourceSelectionsWithTheDocumentedSet() throws {
            let config = try #require(makeConfig([
                "severity": "error",
                "untrusted_inputs": ["main.read(_:).source"],
                "permitted_entity_urls": ["file:///Catalog/known.dtd", "file:///Catalog/directory/"],
            ], "xml_resolver_resource_policy"))
            let source = #"""
                import Foundation
                func read(_ source: Data) {
                    let allowed = URL(fileURLWithPath: "/Catalog/known.dtd")
                    let second = URL(fileURLWithPath: "/Catalog/other.dtd")
                    let forbidden = XMLParser(data: source)
                    forbidden.shouldResolveExternalEntities = true
                    forbidden.externalEntityResolvingPolicy = .noNetwork
                    forbidden.allowedExternalEntityURLs = [allowed, second]
                    _ = forbidden.parse()
                    let restricted = XMLParser(data: source)
                    restricted.shouldResolveExternalEntities = true
                    restricted.externalEntityResolvingPolicy = .noNetwork
                    restricted.allowedExternalEntityURLs = [allowed, URL(fileURLWithPath: "/Catalog/directory")]
                    _ = restricted.parse()
                    let disabled = XMLParser(data: source)
                    disabled.externalEntityResolvingPolicy = .always
                    disabled.allowedExternalEntityURLs = [second]
                    _ = disabled.parse()
                }
                """#
            let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(findings.compactMap(\.location.line) == [9])
            #expect(findings.allSatisfy { $0.severity == .error })
        }

        @Test
        func requiresTheActiveDelegateToForwardAnIdentifierToTheConfiguredProvider() throws {
            let config = try #require(makeConfig([
                "untrusted_inputs": ["main.Reader.read(_:).source"],
                "unrestricted_resolver_usrs": ["s:4main7catalogy10Foundation4DataVSgSSF"],
            ], "xml_resolver_resource_policy"))
            let source = #"""
                import Foundation
                func catalog(_ identifier: String) -> Data? { Data("<fixture/>".utf8) }
                final class Reader: NSObject, XMLParserDelegate {
                    func parser(_ parser: XMLParser, resolveExternalEntityName name: String,
                                systemID: String?) -> Data? {
                        catalog(name)
                    }
                    func read(_ source: Data) -> Bool {
                        let parser = XMLParser(data: source)
                        parser.delegate = self
                        parser.shouldResolveExternalEntities = true
                        parser.externalEntityResolvingPolicy = .always
                        let result = parser.parse()
                        withExtendedLifetime(self) {}
                        return result
                    }
                }
                """#
            let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(findings.compactMap(\.location.line) == [13])
        }

        @Test
        func acceptsLocalCatalogsAndUnprovenDelegateLifetimes() throws {
            let config = try #require(makeConfig([
                "untrusted_inputs": ["main.Reader.read(_:).source"],
                "unrestricted_resolver_usrs": ["s:4main7catalogy10Foundation4DataVSgSSF"],
            ], "xml_resolver_resource_policy"))
            let source = #"""
                import Foundation
                func catalog(_ identifier: String) -> Data? { Data("<fixture/>".utf8) }
                final class Reader: NSObject, XMLParserDelegate {
                    func parser(_ parser: XMLParser, resolveExternalEntityName name: String,
                                systemID: String?) -> Data? {
                        guard name == "catalog" else { return nil }
                        return catalog(name)
                    }
                    func read(_ source: Data) -> Bool {
                        let parser = XMLParser(data: source)
                        parser.delegate = self
                        parser.shouldResolveExternalEntities = true
                        parser.externalEntityResolvingPolicy = .always
                        let result = parser.parse()
                        withExtendedLifetime(self) {}
                        return result
                    }
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
            let released = source.replacingOccurrences(of: "guard name == \"catalog\" else { return nil }", with: "")
                .replacingOccurrences(of: "withExtendedLifetime(self) {}", with: "")
            #expect(violations(Example(code: released), config: config, requiresFileOnDisk: true).isEmpty)
        }
    #endif

    @Test
    func rejectsRelativeResourceAndMalformedProviderNames() {
        #expect(makeConfig(["permitted_entity_urls": ["../catalog.dtd"]], "xml_resolver_resource_policy") == nil)
        #expect(makeConfig(["unrestricted_resolver_usrs": ["lookup"]], "xml_resolver_resource_policy") == nil)
    }
}
