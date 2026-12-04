#if os(macOS)
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DocumentWindowAlertSheetRuleTests {
    @Test
    func handlesSwitchResponsesInTheWindowCompletion() throws {
        let config = try #require(makeConfig(nil, DocumentWindowAlertSheetRule.identifier))
        let file = Example(code: """
            import AppKit
            final class Document: NSDocument {
                @IBAction func verify(_ sender: Any?) {
                    guard let window = windowForSheet else { return }
                    let dialog = AppKit.NSAlert()
                    let button = dialog.runModal()
                    switch button {
                    case .alertFirstButtonReturn: window.title = "First"
                    default: window.title = "Other"
                    }
                }
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == 1)
    }
}
#endif
