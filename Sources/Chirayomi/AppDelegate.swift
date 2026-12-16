import AppKit
import ChirayomiCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let configFile = ConfigFile()
    private var scanner: Scanner!
    private var statusItem: NSStatusItem!
    private var yomitanStatus = "Yomitan: …"
    private var ankiStatus = "Anki: …"
    /// The app in front before the menu opened.
    private var front: NSRunningApplication?

    func applicationDidFinishLaunching(_ notification: Notification) {
        var config = Config()
        do { config = try configFile.load() } catch {
            let alert = NSAlert()
            alert.messageText = "config.json can’t be read. The defaults are used."
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
        scanner = Scanner(config: config)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "text.magnifyingglass", accessibilityDescription: "Chirayomi")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        front = NSWorkspace.shared.frontmostApplication
        rebuild(menu)
        Task {
            let service = scanner.service
            yomitanStatus = await (try? service?.yomitan.version()).map { "Yomitan: \($0)" } ?? "Yomitan: not connected"
            ankiStatus = await (try? service?.anki.version()) != nil ? "Anki: connected" : "Anki: not connected"
            rebuild(menu)
        }
    }

    private func rebuild(_ menu: NSMenu) {
        menu.removeAllItems()
        func item(_ title: String, _ action: Selector?, on: Bool = false, in target: NSMenu) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = on ? .on : .off
            target.addItem(item)
            return item
        }
        _ = item(yomitanStatus, nil, in: menu)
        _ = item(ankiStatus, nil, in: menu)
        if !CGPreflightScreenCaptureAccess() { _ = item("Allow Screen Recording…", #selector(openPrivacy), in: menu) }
        menu.addItem(.separator())
        _ = item("Enabled", #selector(toggleEnabled), on: scanner.isEnabled, in: menu)
        let keys = NSMenu()
        for key in ScanKey.allCases {
            item(key.rawValue.capitalized, #selector(chooseKey), on: scanner.config.scanKey == key, in: keys).representedObject = key.rawValue
        }
        item("Scan Key", nil, in: menu).submenu = keys
        if let front, let id = front.bundleIdentifier, id != Bundle.main.bundleIdentifier {
            item("Ignore \(front.localizedName ?? id)", #selector(toggleIgnored), on: scanner.config.ignoredApps.contains(id), in: menu).representedObject = id
        }
        menu.addItem(.separator())
        _ = item("Show config.json", #selector(showConfig), in: menu)
        _ = item("Quit Chirayomi", #selector(quit), in: menu)
    }

    private func change(_ edit: (inout Config) -> Void) {
        do { scanner.config = try configFile.update(edit) } catch { show(error) }
    }

    private func show(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "config.json can’t be read or written. It was left as it is."
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    @objc private func toggleEnabled() { scanner.isEnabled.toggle() }
    @objc private func chooseKey(_ item: NSMenuItem) {
        guard let key = (item.representedObject as? String).flatMap(ScanKey.init) else { return }
        change { $0.scanKey = key }
    }
    @objc private func toggleIgnored(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        change { if let index = $0.ignoredApps.firstIndex(of: id) { $0.ignoredApps.remove(at: index) } else { $0.ignoredApps.append(id) } }
    }
    @objc private func openPrivacy() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }
    @objc private func showConfig() {
        do { try configFile.createIfMissing() } catch { return show(error) }
        NSWorkspace.shared.activateFileViewerSelecting([configFile.url])
    }
    @objc private func quit() { NSApp.terminate(nil) }
}
