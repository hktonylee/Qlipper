import AppKit
import Testing
@testable import Qlipper

@MainActor @Test func excludedCopiesStaySkipped() {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    var clipboard = Clipboard(board)
    board.setString("foreground", forType: .string)
    #expect(clipboard.readChange(frontmost: "com.apple.Passwords") == nil)
    #expect(clipboard.readChange(frontmost: "com.apple.TextEdit") == nil)

    board.clearContents()
    clipboard = Clipboard(board, excludedApps: ["com.example.private"])
    board.setString("background", forType: .string)
    board.setString("com.example.private", forType: .init("org.nspasteboard.source"))
    #expect(clipboard.readChange(frontmost: "com.apple.TextEdit") == nil)
    #expect(clipboard.readChange() == nil)

    board.clearContents()
    board.setString("quick switch", forType: .string)
    clipboard.appDeactivated("com.example.private")
    #expect(clipboard.readChange() == nil)

    board.clearContents()
    board.setString("normal", forType: .string)
    board.setString("com.apple.TextEdit", forType: .init("org.nspasteboard.source"))
    clipboard.appDeactivated("com.apple.TextEdit")
    #expect(clipboard.readChange(frontmost: "com.apple.TextEdit") == "normal")
}
