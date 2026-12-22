import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Equatable {
    let code: UInt32
    let modifiers: UInt32
    let key: String

    static let standard = Shortcut(code: UInt32(kVK_ANSI_V), modifiers: UInt32(cmdKey | shiftKey), key: "V")

    var title: String {
        let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        return symbols.compactMap { modifiers & UInt32($0.0) != 0 ? $0.1 : nil }.joined() + key
    }

    static func from(_ event: NSEvent) -> Shortcut? {
        let flags = event.modifierFlags
        guard !flags.intersection([.command, .control, .option]).isEmpty,
              let value = event.characters(byApplyingModifiers: []), let char = value.first else { return nil }
        let special = [kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_LeftArrow: "←",
                       kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Delete: "⌫"]
        let key: String
        if let name = special[Int(event.keyCode)] {
            key = name
        } else if char.isLetter || char.isNumber || char.isPunctuation || char.isSymbol {
            key = value.uppercased()
        } else {
            return nil
        }
        var mask = 0
        if flags.contains(.command) { mask |= cmdKey }
        if flags.contains(.shift) { mask |= shiftKey }
        if flags.contains(.option) { mask |= optionKey }
        if flags.contains(.control) { mask |= controlKey }
        return Shortcut(code: UInt32(event.keyCode), modifiers: UInt32(mask), key: key)
    }

    static func load(from defaults: UserDefaults) -> Shortcut {
        guard let data = defaults.data(forKey: "shortcut"),
              let saved = try? JSONDecoder().decode(Shortcut.self, from: data) else { return .standard }
        return saved
    }

    func save(to defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: "shortcut")
    }
}
