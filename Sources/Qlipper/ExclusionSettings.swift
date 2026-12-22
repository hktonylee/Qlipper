import AppKit
import UniformTypeIdentifiers

@MainActor
final class ExclusionSettings: NSObject {
    static let defaultApps: Set<String> = ["com.apple.Passwords"]
    private let defaults: UserDefaults
    private let menu = NSMenu(title: "Excluded Apps")
    private(set) var apps: Set<String> {
        didSet {
            defaults.set(apps.sorted(), forKey: "excludedApps")
            onChange?(apps)
            rebuild()
        }
    }
    var onChange: ((Set<String>) -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        apps = defaults.stringArray(forKey: "excludedApps").map { Set($0) } ?? Self.defaultApps
    }

    func addSettings(to parent: NSMenu) {
        let settings = NSMenu(title: "Settings")
        parent.addItem(withTitle: settings.title, action: nil, keyEquivalent: "").submenu = settings
        settings.addItem(withTitle: menu.title, action: nil, keyEquivalent: "").submenu = menu
        rebuild()
    }

    private func rebuild() {
        menu.removeAllItems()
        menu.addItem(withTitle: "Add App…", action: #selector(chooseApp), keyEquivalent: "").target = self
        if !apps.isEmpty { menu.addItem(.separator()) }
        for id in apps.sorted() {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            let name = url.map { FileManager.default.displayName(atPath: $0.path) } ?? id
            let item = menu.addItem(withTitle: name, action: nil, keyEquivalent: "")
            item.toolTip = id
            let actions = NSMenu(title: name)
            let remove = actions.addItem(withTitle: "Remove", action: #selector(removeApp), keyEquivalent: "")
            remove.representedObject = id
            remove.target = self
            item.submenu = actions
        }
    }

    @objc private func chooseApp() {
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

    @objc private func removeApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        apps.remove(id)
    }
}
