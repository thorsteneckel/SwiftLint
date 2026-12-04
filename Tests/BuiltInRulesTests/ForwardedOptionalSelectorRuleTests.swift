import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ForwardedOptionalSelectorRuleTests {
    #if os(macOS)
        @Test
        func checksSwitchSelectorsAgainstImplementedRequirements() throws {
            let config = try #require(makeConfig(["severity": "error"], "forwarded_optional_selector"))
            let source = #"""
                import Foundation
                @objc private protocol Listener {
                    @objc optional func refresh()
                    @objc optional func echo(_ value: NSString)
                    @objc optional func unused()
                }
                private final class Sink: NSObject, Listener {
                    func refresh() {}
                    func echo(_ value: NSString) {}
                }
                private final class Proxy: NSObject, Listener {
                    private let sink: Sink
                    init(_ sink: Sink) { self.sink = sink }
                    override func forwardingTarget(for selected: Selector!) -> Any? {
                        switch selected {
                        case #selector(Listener.refresh): return self.sink
                        case #selector(Listener.echo(_:)): return sink
                        case #selector(Listener.unused): return sink
                        default: return super.forwardingTarget(for: selected)
                        }
                    }
                    override func responds(to name: Selector!) -> Bool { return super.responds(to: name) }
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [16, 17])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func keepsExistingImplementationsUnknownOrUnavailableTargets() throws {
            let config = try #require(makeConfig(["severity": "error"], "forwarded_optional_selector"))
            let source = #"""
                import Foundation
                @objc private protocol Listener { @objc optional func refresh() }
                private final class Sink: NSObject, Listener { func refresh() {} }
                private final class Absent: NSObject, Listener {}
                private final class AlreadyImplements: NSObject, Listener {
                    let sink = Sink()
                    func refresh() {}
                    override func forwardingTarget(for name: Selector!) -> Any? {
                        if name == #selector(Listener.refresh) { return sink }
                        return nil
                    }
                }
                private final class NoCallback: NSObject, Listener {
                    let sink = Absent()
                    override func forwardingTarget(for name: Selector!) -> Any? {
                        if name == #selector(Listener.refresh) { return sink }
                        return nil
                    }
                }
                private final class WeakTarget: NSObject, Listener {
                    weak var sink: Sink?
                    override func forwardingTarget(for name: Selector!) -> Any? {
                        if name == #selector(Listener.refresh) { return sink }
                        return nil
                    }
                }
                private final class DynamicTarget: NSObject, Listener {
                    let sink = Sink()
                    override func forwardingTarget(for name: Selector!) -> Any? {
                        if name == NSSelectorFromString("refresh") { return sink }
                        return nil
                    }
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func keepsExplicitPoliciesExtensionsAndCustomPatternOperators() throws {
            let config = try #require(makeConfig(["severity": "error"], "forwarded_optional_selector"))
            let source = #"""
                import Foundation
                @objc private protocol Listener { @objc optional func refresh() }
                private final class Sink: NSObject, Listener { func refresh() {} }
                private final class Restricted: NSObject, Listener {
                    let sink = Sink()
                    override func forwardingTarget(for name: Selector!) -> Any? {
                        if name == #selector(Listener.refresh) { return sink }
                        return nil
                    }
                    override func responds(to name: Selector!) -> Bool {
                        guard name != #selector(Listener.refresh) else { return false }
                        return super.responds(to: name)
                    }
                }
                private final class Customized: NSObject, Listener {
                    let sink = Sink()
                    override func forwardingTarget(for name: Selector!) -> Any? {
                        switch name {
                        case #selector(Listener.refresh): return sink
                        default: return nil
                        }
                    }
                }
                private func ~= (lhs: Selector, rhs: Selector?) -> Bool { false }
                private final class Extended: NSObject, Listener {
                    let sink = Sink()
                    override func forwardingTarget(for name: Selector!) -> Any? {
                        if name == #selector(Listener.refresh) { return sink }
                        return nil
                    }
                }
                extension Extended { func helper() {} }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func checksReversedSelectorComparisonAndConstantResponse() throws {
            let config = try #require(makeConfig(["severity": "error"], "forwarded_optional_selector"))
            let source = #"""
                import Foundation
                @objc private protocol Listener { @objc optional func refresh() }
                private final class Sink: NSObject, Listener { func refresh() {} }
                private final class Proxy: NSObject, Listener {
                    let sink = Sink()
                    override func forwardingTarget(for selected: Selector!) -> Any? {
                        if #selector(Listener.refresh) == selected { return self.sink }
                        return nil
                    }
                    override func responds(to name: Selector!) -> Bool { false }
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [7])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func keepsShadowedBranchesAlternateOperatorsAndExtensionWitnesses() throws {
            let config = try #require(makeConfig(["severity": "error"], "forwarded_optional_selector"))
            let source = #"""
                import Foundation
                @objc private protocol Listener { @objc optional func refresh() }
                private final class Sink: NSObject, Listener { func refresh() {} }
                private final class Shadowed: NSObject, Listener {
                    let sink = Sink()
                    override func forwardingTarget(for name: Selector!) -> Any? {
                        if name != nil { return nil }
                        if name == #selector(Listener.refresh) { return sink }
                        return nil
                    }
                }
                private final class CustomEquality: NSObject, Listener {
                    let sink = Sink()
                    override func forwardingTarget(for name: Selector!) -> Any? {
                        if name == #selector(Listener.refresh) { return sink }
                        return nil
                    }
                }
                private func == (lhs: Selector?, rhs: Selector) -> Bool { false }
                private final class ImplementedInExtension: NSObject, Listener {
                    let sink = Sink()
                    override func forwardingTarget(for name: Selector!) -> Any? {
                        switch name {
                        case #selector(Listener.refresh): return sink
                        default: return nil
                        }
                    }
                }
                private typealias AlternateName = ImplementedInExtension
                extension AlternateName { func refresh() {} }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }
    #endif
}
