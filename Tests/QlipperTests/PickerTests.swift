import AppKit
import Testing
@testable import Qlipper

@MainActor @Test func pickerPreview() {
    let result = Picker.preview("📋 HAX\nhax", matching: "hax")
    #expect(result.string == "📋 HAX\nhax")
    for index in [3, 7] {
        #expect(result.attribute(.font, at: index, effectiveRange: nil) as? NSFont == .boldSystemFont(ofSize: 14))
    }
    #expect(result.attribute(.font, at: 6, effectiveRange: nil) as? NSFont == .systemFont(ofSize: 14))
    let long = String(repeating: "a", count: 301)
    #expect(Picker.preview(long, matching: "").length == 300)
    #expect(Picker.preview(long, matching: "x") == Picker.preview(long, matching: ""))
}

@MainActor @Test func multilinePreview() {
    #expect(Picker.preview("one\r\n  two\n", matching: "").string == "one\n  two")
    #expect(Picker.preview("one\n\nthree", matching: "").string == "one\n\nthree")
    #expect(Picker.preview("one\ntwo\nthree\nfour", matching: "").string == "one\ntwo\nthree…")
}
