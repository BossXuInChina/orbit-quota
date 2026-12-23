import SwiftUI
import Combine
import UserNotifications

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, UNUserNotificationCenterDelegate {
    let store = Monitor()
    let panel = NSPopover()
    var item: NSStatusItem!
    private var lastStrip: MenuStrip?
    var updates: AnyCancellable?
    func applicationDidFinishLaunching(_ notification: Notification) {
        if NSRunningApplication.runningApplications(withBundleIdentifier:Bundle.main.bundleIdentifier!).contains(where: { $0.processIdentifier != getpid() }) {
            NSApp.terminate(nil); return
        }
        item = NSStatusBar.system.statusItem(withLength:store.strip.length)
        if let button = item.button {
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
            button.target = self; button.action = #selector(toggle)
        }
        panel.behavior = .transient
        panel.delegate = self
        let host = NSHostingController(rootView:Panel(store:store))
        host.sizingOptions = []
        panel.contentViewController = host
        panel.contentSize = NSSize(width:386,height:522)
        updates = store.objectWillChange.debounce(for:.milliseconds(35), scheduler:DispatchQueue.main).sink { [weak self] in self?.update() }
        UNUserNotificationCenter.current().delegate = self
        update()
        store.start()
    }
    func popoverWillShow(_ notification: Notification) {
        store.panelOpen = true
    }
    func popoverDidClose(_ notification: Notification) {
        store.panelOpen = false
        if store.page == "confirm" { store.page = "home" }
    }
    func applicationWillTerminate(_ notification: Notification) { store.shutdown() }
    private func update() {
        let strip = store.strip
        if strip != lastStrip {
            if strip.length != item.length { item.length = strip.length }
            item.button?.image = strip.image()
            lastStrip = strip
        }
        let detail = store.menuDescription
        if item.button?.toolTip != detail {
            item.button?.toolTip = detail
            item.button?.setAccessibilityLabel(detail)
        }
    }
    @objc func toggle() {
        guard let button = item.button else { return }
        if panel.isShown { panel.performClose(nil); return }
        store.appeared()
        NSApp.activate(ignoringOtherApps:true)
        panel.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
        panel.contentViewController?.view.window?.makeKey()
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner,.list])
    }
}
@main struct Orbit {
    @MainActor static func main() {
        umask(0o077)
        // A retired report command must never start the GUI or trigger a quota query.
        if CommandLine.arguments.dropFirst().first == "--grok-used" { exit(EX_USAGE) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
