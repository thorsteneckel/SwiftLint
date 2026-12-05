import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct XMLReaderContractRuleTests {
    @Test
    func checksOnlyTheRegisteredOverloadInputAndContract() throws {
        let config = try #require(makeConfig([
            "severity": "error",
            "reader_inputs": [
                "1|s:4main7xmlRead_5flagsySS_SitF",
                "2|s:4main7xmlRead_5bytesySi_SStF",
            ],
            "restricted_reader_usrs": ["s:4main7xmlRead_5bytesySi_SStF"],
            "untrusted_inputs": ["main.consume(_:local:).payload"],
        ], "xml_reader_contract"))
        let source = #"""
            import Foundation
            func xmlRead(_ bytes: String, flags: Int) {}
            func xmlRead(_ flags: Int, bytes: String) {}
            func consume(_ payload: String, local: String) {
                let external = payload
                xmlRead(external, flags: 1)
                xmlRead(1, bytes: payload)
                xmlRead(local, flags: 1)
                xmlRead("<fixture/>", flags: 0)
            }
            """#
        let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [6])
        #expect(findings.allSatisfy { $0.severity == .error && $0.reason.hasPrefix("Review the installed XML reader") })
    }

    @Test
    func distinguishesKnownOpenReadersAndConstructors() throws {
        let initializer = "s:4main13PackageReaderV4dataACSays5UInt8VG_tcfc"
        let method = "s:4main13PackageReaderV4readyySays5UInt8VGF"
        let config = try #require(makeConfig([
            "reader_inputs": ["1|" + initializer, "1|" + method],
            "unrestricted_reader_usrs": [method],
            "untrusted_inputs": ["main.consume(_:).payload"],
        ], "xml_reader_contract"))
        let source = #"""
            import Foundation
            struct PackageReader {
                init(data: [UInt8]) {}
                func read(_ bytes: [UInt8]) {}
                func read(_ text: String) {}
            }
            func consume(_ payload: [UInt8]) {
                let reader = PackageReader(data: payload)
                reader.read(payload)
                reader.read("<fixture/>")
            }
            """#
        let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line).sorted() == [8, 9])
        #expect(findings.contains { $0.reason.contains("permits unrestricted") })
        #expect(findings.contains { $0.reason.contains("document its external-resource policy") })
    }

    #if canImport(Darwin)
    @Test
    func keepsOrdinaryFoundationReadersAndUnregisteredMethods() throws {
        let config = try #require(makeConfig([
            "reader_inputs": ["1|c:objc(cs)NSXMLParser(im)initWithData:"],
            "untrusted_inputs": ["main.consume(_:).payload"],
        ], "xml_reader_contract"))
        let source = #"""
            import Foundation
            func consume(_ payload: Data) {
                let parser = XMLParser(data: payload)
                _ = parser.parse()
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
    #endif

    @Test
    func requiresConsistentReaderPositionsAndPolicies() {
        let reader = "s:4main4readyySSF"
        for entry in ["0|" + reader, "-1|" + reader, "1|name", "1|", "bad"] {
            #expect(makeConfig(["reader_inputs": [entry]], "xml_reader_contract") == nil)
        }
        #expect(makeConfig([
            "reader_inputs": ["1|" + reader],
            "restricted_reader_usrs": [reader],
            "unrestricted_reader_usrs": [reader],
        ], "xml_reader_contract") == nil)
    }
}
