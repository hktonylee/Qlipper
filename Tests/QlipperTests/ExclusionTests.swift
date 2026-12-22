import AppKit
import Testing
@testable import Qlipper

@MainActor @Test func excludedCopiesStaySkipped() {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    var clipboard = Clipboard(board)
    board.clearContents()
    board.setString("foreground", forType: .string)
    #expect(clipboard.readChange(frontmost: "com.apple.Passwords") == nil)
    #expect(clipboard.readChange(frontmost: "com.apple.TextEdit") == nil)

    clipboard = Clipboard(board, excludedApps: ["com.example.private"])
    board.clearContents()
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
    #expect(clipboard.readChange(frontmost: "com.apple.TextEdit") == PasteboardContent("normal"))
}

@MainActor @Test func excludedAppsSettings() throws {
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = ExclusionSettings(defaults: defaults)
    #expect(settings.apps == ["com.apple.Passwords"])
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    var clipboard = Clipboard(board)
    settings.onChange = { clipboard.excludedApps = $0 }

    settings.removeApp("com.apple.Passwords")
    #expect(ExclusionSettings(defaults: defaults).apps.isEmpty)
    #expect(clipboard.excludedApps.isEmpty)
    board.clearContents()
    board.setString("allowed", forType: .string)
    #expect(clipboard.readChange(frontmost: "com.apple.Passwords") == PasteboardContent("allowed"))

    settings.addApp("com.example.private")
    settings.addApp("com.example.private")
    #expect(settings.apps == ["com.example.private"])
    #expect(ExclusionSettings(defaults: defaults).apps == ["com.example.private"])
    board.clearContents()
    board.setString("excluded", forType: .string)
    #expect(clipboard.readChange(frontmost: "com.example.private") == nil)
}
