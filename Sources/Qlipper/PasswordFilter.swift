import Foundation

enum PasswordFilter {
    static func shouldSkip(_ text: String, defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: "filterPasswords") && matches(text)
    }

    // Estimate Shannon entropy per character for single, password-like tokens.
    static func matches(_ text: String) -> Bool {
        let bytes = text.utf8
        guard (8...256).contains(bytes.count), bytes.allSatisfy({ (33...126).contains($0) }),
              !text.contains("://"), !text.hasPrefix("/") else { return false }
        let groups = [text.contains(where: \.isUppercase), text.contains(where: \.isLowercase),
                      text.contains(where: \.isNumber), text.contains { !$0.isLetter && !$0.isNumber }]
        guard groups.filter({ $0 }).count >= 3 else { return false }
        let frequencies = Dictionary(grouping: bytes, by: { $0 })
        let entropy = frequencies.values.reduce(0.0) { sum, group in
            let p = Double(group.count) / Double(bytes.count)
            return sum - p * log2(p)
        }
        return entropy >= (bytes.count < 12 ? 3 : 3.4)
    }
}
