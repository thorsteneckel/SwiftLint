import Foundation
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct XMLTreeReaderPolicyRuleTests {
    #if os(macOS)
        @Test
        func checksTheReaderUsedByAConcreteTreeBuilder() throws {
            let config = try #require(makeConfig([
                "severity": "error",
                "untrusted_inputs": ["main.Tree.read(_:).input"],
            ], "xml_tree_reader_policy"))
            let source = #"""
                import Foundation
                private final class Tree: NSObject, XMLParserDelegate {
                    let root = XMLElement(name: "root")
                    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                                qualifiedName qName: String?, attributes: [String: String]) {
                        let node = XMLElement(name: name)
                        root.addChild(node)
                    }
                    func read(_ input: Data) -> XMLElement {
                        let parser = XMLParser(data: input)
                        parser.delegate = self
                        parser.shouldResolveExternalEntities = true
                        parser.externalEntityResolvingPolicy = .always
                        _ = parser.parse()
                        return self.root
                    }
                }
                """#
            let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(findings.compactMap(\.location.line) == [14])
            #expect(findings.allSatisfy { $0.severity == .error })

            let local = "XMLParser(data: Data(\"<root/>\".utf8))"
            let allowlist = "parser.allowedExternalEntityURLs = []; _ = parser.parse()"
            let controls = [
                source.replacingOccurrences(of: " = .always", with: " = .never"),
                source.replacingOccurrences(of: " = true", with: " = false"),
                source.replacingOccurrences(of: "XMLElement(name: name)", with: "XMLElement(name: \"fixture\")"),
                source.replacingOccurrences(of: "private final class", with: "final class"),
                source.replacingOccurrences(of: "XMLParser(data: input)", with: local),
                source.replacingOccurrences(of: "_ = parser.parse()", with: allowlist),
            ]
            for code in controls {
                #expect(violations(Example(code: code), config: config, requiresFileOnDisk: true).isEmpty)
            }
        }

        @Test
        func recognizesAConfiguredWriterUsedByTheEventWitness() throws {
            let config = try #require(makeConfig([
                "untrusted_inputs": ["main.Tree.read(_:).input"],
                "tree_writer_usrs": ["s:4main10appendNodeyySSF"],
            ], "xml_tree_reader_policy"))
            let source = #"""
                import Foundation
                func appendNode(_ name: String) {}
                private final class Tree: NSObject, XMLParserDelegate {
                    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                                qualifiedName qName: String?, attributes: [String: String]) {
                        appendNode(name)
                    }
                    func read(_ input: Data) -> Bool {
                        let parser = XMLParser(data: input)
                        parser.shouldResolveExternalEntities = true
                        parser.externalEntityResolvingPolicy = .always
                        parser.delegate = self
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
        func defersToTheDelegateResolverAndLeavesEventCountersUnchanged() throws {
            let inputs = ["untrusted_inputs": ["main.Tree.read(_:).input"]]
            let config = try #require(makeConfig(inputs, "xml_tree_reader_policy"))
            let source = #"""
                import Foundation
                private final class Tree: NSObject, XMLParserDelegate {
                    let root = XMLElement(name: "fixture")
                    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                                qualifiedName qName: String?, attributes: [String: String]) {
                        root.addChild(XMLElement(name: name))
                    }
                    func parser(_ parser: XMLParser, resolveExternalEntityName name: String,
                                systemID: String?) -> Data? { nil }
                    func read(_ input: Data) -> XMLElement {
                        let parser = XMLParser(data: input)
                        parser.shouldResolveExternalEntities = true
                        parser.externalEntityResolvingPolicy = .always
                        parser.delegate = self
                        _ = parser.parse()
                        return self.root
                    }
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }
    #endif

    @Test
    func rejectsInvalidWriterIdentifiers() {
        #expect(makeConfig(["tree_writer_usrs": ["appendNode"]], "xml_tree_reader_policy") == nil)
    }
}
