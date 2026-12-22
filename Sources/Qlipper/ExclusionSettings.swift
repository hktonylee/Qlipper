import AppKit
import Combine
import UniformTypeIdentifiers

@MainActor
final class ExclusionSettings: ObservableObject {
    static let defaultApps: Set<String> = ["com.apple.Passwords"]
    private let defaults: UserDefaults
    @Published private(set) var apps: Set<String> {
        didSet {
            defaults.set(apps.sorted(), forKey: "excludedApps")
            onChange?(apps)
        }
    }
    var onChange: ((Set<String>) -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        apps = defaults.stringArray(forKey: "excludedApps").map { Set($0) } ?? Self.defaultApps
    }

    func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Exclude"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let id = Bundle(url: url)?.bundleIdentifier else {
            let alert = NSAlert()
            alert.messageText = "Couldn’t find a bundle identifier for this app."
            alert.runModal()
            return
        }
        addApp(id)
    }

    func addApp(_ id: String) {
        apps.insert(id)
    }

    func removeApp(_ id: String) {
        apps.remove(id)
    }
}
