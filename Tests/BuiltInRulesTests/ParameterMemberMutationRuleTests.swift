@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ParameterMemberMutationRuleTests {
    @Test
    func resolvesTheNearestBindingAtEachWrite() {
        let source = """
        func update(_ person: Person) {
            person.name = first
            do {
                let person = Person()
                person.name = second
            }
            for person in people { person.name = third }
            run { [person = Person()] in person.name = fourth }
            run { person.name = fifth }
            person.name = last
        }
        """
        let result = ParameterMemberMutationRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.compactMap(\.location.line).sorted() == [2, 9, 10])
    }

    @Test
    func excludesExplicitInOutAndReadsInsideWriteTargets() {
        let source = """
        func update(_ key: Key, store: inout Store) {
            store[key.value] = key.name
            mutate(&store[key.value])
            apply { (value: inout Store) in value[key.value] = key.name }
        }
        """
        #expect(ParameterMemberMutationRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func onlyFollowsPlainAliasesOfIdentifiableClassParameters() {
        let source = """
        final class User { var count = 0 }
        struct Copy { var count: Int { get { 0 } nonmutating set {} } }
        func edit(_ u: User, _ c: Copy, _ writable: inout User) {
            let alias = u
            alias.count += 1
            let value = c
            value.count = 2
            let other = writable
            other.count = 3
            do { let alias = User(); alias.count = 4 }
        }
        """
        let result = ParameterMemberMutationRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.compactMap(\.location.line) == [5])
    }

    @Test
    func followsTypedAliasChainsAndRespectsShadowing() {
        let source = """
        final class User { var count = 0 }
        func edit(_ user: User, _ writable: inout User) {
            let first: User = user
            let second: User = first
            second.count += 1
            do { let first = User(); let second: User = first; second.count = 2 }
            do { final class User { var count = 0 }; let copy: User = User(); copy.count = 3 }
            let mutable: User = writable
            mutable.count = 4
        }
        """
        let result = ParameterMemberMutationRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.compactMap(\.location.line) == [5])
    }

    @Test
    func usesConfiguredSeverityAndLocalDisable() throws {
        let source = """
        func edit(_ person: Person) {
            // swiftlint:disable:next parameter_member_mutation
            person.name = first
            person.name = last
        }
        """
        let config = try #require(makeConfig(["severity": "error"], ParameterMemberMutationRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.map(\.location.line) == [4])
        #expect(result.map(\.severity) == [.error])
    }
}
