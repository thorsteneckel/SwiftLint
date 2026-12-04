import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct BlockingEventLoopCallRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesTheChannelRequirementAndEnqueuedClosure() throws {
        let path = URL.cwd.appending(path: "Callbacks.swift")
        let code = """
            import Foundation
            struct ChannelHandlerContext {}
            protocol ChannelHandler { func handlerAdded(context: ChannelHandlerContext) }
            protocol EventLoop { func execute(_ work: () -> Void) }
            struct Handler: ChannelHandler {
                func handlerAdded(context: ChannelHandlerContext) { Thread.sleep(forTimeInterval: 0.1) }
                func handlerAdded(context: Int) { Thread.sleep(forTimeInterval: 0.1) }
            }
            func work(on loop: any EventLoop, file: URL) {
                loop.execute { _ = try? Data(contentsOf: file) }
                _ = try? Data(contentsOf: file)
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let rule = BlockingEventLoopCallRule()
        let nio = ["-module-name", "NIOCore", "-sdk", sdkPath(), path.filepath]
        #expect(rule.validate(file: file, compilerArguments: nio).compactMap(\.location.line) == [6, 10])
        let app = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        #expect(rule.validate(file: file, compilerArguments: app).isEmpty)
    }
}
