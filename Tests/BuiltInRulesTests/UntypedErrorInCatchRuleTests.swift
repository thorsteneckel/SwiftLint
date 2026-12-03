@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct UntypedErrorInCatchRuleTests {
    @Test(arguments: ["\n", "\r", "\r\n"])
    func correctsOnlyTheUnchangedImplicitBinding(lineBreak: String) {
        for header in ["catch let error", "catch(let error)", "catch (let error)"] {
            let source = "do { try work() } \(header) {\(lineBreak)    print(error)\(lineBreak)}"
            let expected = "do { try work() } catch {\(lineBreak)    print(error)\(lineBreak)}"
            let file = SwiftLintFile(contents: source)
            let rule = UntypedErrorInCatchRule()
            #expect(rule.validate(file: file).count == 1)
            #expect(rule.correct(file: file) == 1)
            #expect(file.contents.utf8.elementsEqual(expected.utf8))
        }
    }

    @Test(arguments: [
        "do { try work() } catch let problem {\n print(problem)\n}",
        "let error = \"outer\"; do { try work() } catch let problem {\n print(error)\n}",
        "do { try work() } catch var error {\n error = replacement; print(error)\n}",
        "do { try work() } catch var problem {\n print(problem)\n}",
        "do { try work() } catch /* keep */ let error {\n print(error)\n}",
        "do { try work() } catch let /* keep */ error {\n print(error)\n}",
        "do { try work() } catch let error /* keep */ {\n print(error)\n}",
        "do { try work() } catch(let error) /* keep */ {\n print(error)\n}",
        "do { try work() } catch (/* keep */ let error) {\n print(error)\n}",
    ])
    func reportsButDoesNotCorrectUnsafeBindingsOrComments(source: String) {
        let file = SwiftLintFile(contents: source)
        let rule = UntypedErrorInCatchRule()
        #expect(rule.validate(file: file).count == 1)
        #expect(rule.correct(file: file) == 0)
        #expect(file.contents.utf8.elementsEqual(source.utf8))
    }

    @Test(arguments: ["\n", "\r", "\r\n"])
    func doesNotRemoveLineBreaksFromCatchHeaders(lineBreak: String) {
        for header in [
            "catch\(lineBreak)let error",
            "catch(\(lineBreak)let error)",
            "catch let\(lineBreak)error",
            "catch (let\(lineBreak)error)",
            "catch let error\(lineBreak)",
        ] {
            let source = "do { try work() } \(header) {\(lineBreak) print(error)\(lineBreak)}"
            let file = SwiftLintFile(contents: source)
            let rule = UntypedErrorInCatchRule()
            #expect(rule.validate(file: file).count == 1)
            #expect(rule.correct(file: file) == 0)
            #expect(file.contents.utf8.elementsEqual(source.utf8))
        }
    }

    @Test(arguments: ["\n", "\r", "\r\n"])
    func doesNotCorrectWhenTheOpeningBraceStartsOnAnotherLine(lineBreak: String) {
        let source = "do { try work() } catch let error\(lineBreak){\(lineBreak) print(error)\(lineBreak)}"
        let file = SwiftLintFile(contents: source)
        let rule = UntypedErrorInCatchRule()
        #expect(rule.validate(file: file).count == 1)
        #expect(rule.correct(file: file) == 0)
        #expect(file.contents.utf8.elementsEqual(source.utf8))
    }

    @Test
    func correctionPreservesTheFollowingLineByteForByte() {
        let source = "let emoji = \"😀\"; do { try work() } catch let error {\r\n report(error)\r\n}"
        let expected = "let emoji = \"😀\"; do { try work() } catch {\r\n report(error)\r\n}"
        let file = SwiftLintFile(contents: source)
        #expect(UntypedErrorInCatchRule().correct(file: file) == 1)
        #expect(file.contents.utf8.elementsEqual(expected.utf8))
    }

    @Test(arguments: [
        "do { try work() } catch let error {\n print(#column, error)\n}",
        "print(#column); do { try work() } catch let error {\n print(error)\n}",
    ])
    func doesNotChangeColumnsInFilesContainingColumnLiteral(source: String) {
        let file = SwiftLintFile(contents: source)
        let rule = UntypedErrorInCatchRule()
        #expect(rule.validate(file: file).count == 1)
        #expect(rule.correct(file: file) == 0)
        #expect(file.contents.utf8.elementsEqual(source.utf8))
    }

    @Test(arguments: [
        "do { try work() } catch let error { print(error) }",
        "do { try work() } catch(let error) {}",
        "do { try work() } catch let error { /* keep */\n print(error)\n}",
        "do { try work() } catch let error { // keep\n print(error)\n}",
    ])
    func doesNotCorrectWhenTokensOrCommentsFollowTheOpeningBrace(source: String) {
        let file = SwiftLintFile(contents: source)
        let rule = UntypedErrorInCatchRule()
        #expect(rule.validate(file: file).count == 1)
        #expect(rule.correct(file: file) == 0)
        #expect(file.contents.utf8.elementsEqual(source.utf8))
    }

    @Test(arguments: [
        "let value = #example({ do { try work() } catch let error {\n print(error)\n} })",
        "#example({ do { try work() } catch let error {\n print(error)\n} })",
        "@available(*, deprecated) func f() { do { try work() } catch let error {\n print(error)\n} }",
        "@Example struct S { func f() { do { try work() } catch let error {\n print(error)\n} } }",
        "let body = { @Sendable in do { try work() } catch let error {\n print(error)\n} }",
    ])
    func doesNotCorrectInsideMacroOrAttributedContexts(source: String) {
        let file = SwiftLintFile(contents: source)
        let rule = UntypedErrorInCatchRule()
        #expect(rule.validate(file: file).count == 1)
        #expect(rule.correct(file: file) == 0)
        #expect(file.contents.utf8.elementsEqual(source.utf8))
    }

    @Test
    func correctsOnlyEnabledCatchClauses() {
        let source = """
            do { try work() }
            // swiftlint:disable:next untyped_error_in_catch
            catch let error {
                print(error)
            }
            do { try work() } catch let error {
                print(error)
            }
            """
        let expected = """
            do { try work() }
            // swiftlint:disable:next untyped_error_in_catch
            catch let error {
                print(error)
            }
            do { try work() } catch {
                print(error)
            }
            """
        let file = SwiftLintFile(contents: source)
        #expect(UntypedErrorInCatchRule().correct(file: file) == 1)
        #expect(file.contents.utf8.elementsEqual(expected.utf8))
    }

    @Test
    func respectsDisableAndEnableRegions() {
        let source = """
            // swiftlint:disable untyped_error_in_catch
            do { try work() } catch let error {
                print(error)
            }
            // swiftlint:enable untyped_error_in_catch
            do { try work() } catch let error {
                print(error)
            }
            """
        let expected = """
            // swiftlint:disable untyped_error_in_catch
            do { try work() } catch let error {
                print(error)
            }
            // swiftlint:enable untyped_error_in_catch
            do { try work() } catch {
                print(error)
            }
            """
        let file = SwiftLintFile(contents: source)
        #expect(UntypedErrorInCatchRule().correct(file: file) == 1)
        #expect(file.contents.utf8.elementsEqual(expected.utf8))
    }

    @Test
    func correctsEnabledCatchInsideAFunctionStartingInADisabledRegion() {
        let source = """
            // swiftlint:disable untyped_error_in_catch
            func f() {
                do { try work() } catch let error {
                    print(error)
                }
                // swiftlint:enable untyped_error_in_catch
                do { try work() } catch let error {
                    print(error)
                }
            }
            """
        let expected = """
            // swiftlint:disable untyped_error_in_catch
            func f() {
                do { try work() } catch let error {
                    print(error)
                }
                // swiftlint:enable untyped_error_in_catch
                do { try work() } catch {
                    print(error)
                }
            }
            """
        let file = SwiftLintFile(contents: source)
        let rule = UntypedErrorInCatchRule()
        #expect(rule.correct(file: file) == 1)
        #expect(file.contents.utf8.elementsEqual(expected.utf8))
        #expect(rule.correct(file: file) == 0)
    }

    @Test
    func correctsEnabledInnerCatchInsideDisabledOuterCatch() {
        let source = """
            // swiftlint:disable untyped_error_in_catch
            do { try work() } catch let error {
                // swiftlint:enable untyped_error_in_catch
                do { try work() } catch let error {
                    print(error)
                }
            }
            """
        let expected = """
            // swiftlint:disable untyped_error_in_catch
            do { try work() } catch let error {
                // swiftlint:enable untyped_error_in_catch
                do { try work() } catch {
                    print(error)
                }
            }
            """
        let file = SwiftLintFile(contents: source)
        let rule = UntypedErrorInCatchRule()
        #expect(rule.correct(file: file) == 1)
        #expect(file.contents.utf8.elementsEqual(expected.utf8))
        #expect(rule.correct(file: file) == 0)
    }

    @Test
    func correctsEnabledOuterAndInnermostCatchAroundDisabledCatch() {
        let source = """
            do { try work() } catch let error {
                // swiftlint:disable untyped_error_in_catch
                do { try work() } catch let error {
                    // swiftlint:enable untyped_error_in_catch
                    do { try work() } catch let error {
                        print(error)
                    }
                }
            }
            """
        let expected = """
            do { try work() } catch {
                // swiftlint:disable untyped_error_in_catch
                do { try work() } catch let error {
                    // swiftlint:enable untyped_error_in_catch
                    do { try work() } catch {
                        print(error)
                    }
                }
            }
            """
        let file = SwiftLintFile(contents: source)
        let rule = UntypedErrorInCatchRule()
        #expect(rule.correct(file: file) == 2)
        #expect(file.contents.utf8.elementsEqual(expected.utf8))
        #expect(rule.correct(file: file) == 0)
    }

    @Test
    func correctsNestedCatchClausesAndCountsEachCorrection() {
        let source = """
            do { try work() } catch let error {
                do { try work() } catch let error {
                    print(error)
                }
                print(error)
            }
            """
        let expected = """
            do { try work() } catch {
                do { try work() } catch {
                    print(error)
                }
                print(error)
            }
            """
        let file = SwiftLintFile(contents: source)
        let rule = UntypedErrorInCatchRule()
        #expect(rule.validate(file: file).count == 2)
        #expect(rule.correct(file: file) == 2)
        #expect(file.contents.utf8.elementsEqual(expected.utf8))
        #expect(rule.correct(file: file) == 0)
        #expect(file.contents.utf8.elementsEqual(expected.utf8))
    }

    @Test
    func keepsDisabledNestedCatchAfterCorrectingOuterCatch() {
        let source = """
            do { try work() } catch let error {
            do { try work() }
            // swiftlint:disable:next untyped_error_in_catch
            catch let error {
                print(error)
            }
            print(error)
            }
            """
        let expected = """
            do { try work() } catch {
            do { try work() }
            // swiftlint:disable:next untyped_error_in_catch
            catch let error {
                print(error)
            }
            print(error)
            }
            """
        let file = SwiftLintFile(contents: source)
        let rule = UntypedErrorInCatchRule()
        #expect(rule.correct(file: file) == 1)
        #expect(file.contents.utf8.elementsEqual(expected.utf8))
        #expect(rule.correct(file: file) == 0)
    }

    @Test
    func keepsDisabledSiblingCatchAfterEarlierCorrection() {
        let source = """
            do { try work() } catch let error {
                print(error)
            }
            do { try work() }
            // swiftlint:disable:next untyped_error_in_catch
            catch let error {
                print(error)
            }
            do { try work() } catch let error {
                print(error)
            }
            """
        let expected = """
            do { try work() } catch {
                print(error)
            }
            do { try work() }
            // swiftlint:disable:next untyped_error_in_catch
            catch let error {
                print(error)
            }
            do { try work() } catch {
                print(error)
            }
            """
        let file = SwiftLintFile(contents: source)
        let rule = UntypedErrorInCatchRule()
        #expect(rule.correct(file: file) == 2)
        #expect(file.contents.utf8.elementsEqual(expected.utf8))
        #expect(rule.correct(file: file) == 0)
    }

    @Test
    func doesNotCorrectAnIncompleteCatchBody() {
        let source = "do { try work() } catch let error { print("
        let file = SwiftLintFile(contents: source)
        #expect(UntypedErrorInCatchRule().correct(file: file) == 0)
        #expect(file.contents.utf8.elementsEqual(source.utf8))
    }
}
