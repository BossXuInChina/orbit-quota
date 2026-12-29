import SwiftUI
import Combine
import UserNotifications

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, UNUserNotificationCenterDelegate {
    let store = Monitor()
    let panel = NSPopover()
    private let expansion=Expansion()
    private var link:CADisplayLink?
    private var startTime:CFTimeInterval?
    private var duration=0.0
    private var target:CGFloat=0

    // Prepare the fixed-size dashboard while the compact panel is idle.
    func popoverDidShow(_ notification:Notification) {
        if panel.isShown && link == nil { prepareDashboard() }
    }
    private func prepareDashboard() {
        guard let bounds=item.button?.window?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else {return}
        let size=CGSize(width:min(1150,bounds.width-36),height:min(795,bounds.height-52))
        if expansion.full != size { expansion.full=size }
        if !expansion.loaded { expansion.loaded=true }
    }
    private func resize(_ expand:Bool) {
        guard panel.isShown, let view=panel.contentViewController?.view,
              expansion.mode == (expand ? .quota : .usage) else {return}
        if expand { prepareDashboard() }
        expansion.gate.expanding=expand
        target=expand ? 1:0
        duration=PanelMotion.duration(expanding:expand)
        panel.animates=false
        expansion.gate.moving=true
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            finishResize()
            return
        }
        // Change hit testing once, before the first resize, not on every tick.
        expansion.mode = .moving
        startTime=nil
        let display=view.displayLink(target:self,selector:#selector(tick(_:)))
        link=display
        display.add(to:.main,forMode:.common)
    }
    @objc private func tick(_ display:CADisplayLink) {
        guard display === link, panel.isShown else {display.invalidate();return}
        // Start on the first display interval. Setup latency must not skip
        // the fast part of the expansion curve.
        let start=startTime ?? display.timestamp
        startTime=start
        let t=max(0,(display.targetTimestamp-start)/duration)
        guard t>0 else {return}
        if t>=1 { finishResize();return }
        step(expansion.gate.expanding ? t : 1-t)
    }
    private func finishResize() {
        link?.invalidate()
        link=nil
        step(target)
        expansion.gate.moving=false
        if target==1 { NotificationCenter.default.post(name:.orbitReload,object:nil) }
    }
    private func step(_ p:CGFloat) {
        if expansion.gate.phase != p { expansion.gate.phase=p }
        let travel=PanelMotion.travel(phase:p,expanding:expansion.gate.expanding)
        let full=expansion.full
        let size=CGSize(width:(386+(full.width-386)*travel).rounded(),height:(522+(full.height-522)*travel).rounded())
        if size != panel.contentSize { panel.contentSize=size }
        if p==0 || p==1 { expansion.mode = p==0 ? .quota : .usage }
    }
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
        let host = NSHostingController(rootView:OrbitSurface(store:store,expansion:expansion,collapse:{ [weak self] in self?.resize(false) }))
        host.sizingOptions = []
        panel.contentViewController = host
        panel.contentSize = NSSize(width:386,height:522)
        updates = store.objectWillChange.debounce(for:.milliseconds(35), scheduler:DispatchQueue.main).sink { [weak self] in self?.update() }
        UNUserNotificationCenter.current().delegate = self
        update()
        Task {
            while !Task.isCancelled {
                _ = await UsageCollector.shared.scan()
                try? await Task.sleep(for:.seconds(60))
            }
        }
        store.showUsage = { [weak self] in self?.resize(true) }
        store.start()
    }
    func popoverWillShow(_ notification: Notification) {
        store.panelOpen = true
    }
    func popoverDidClose(_ notification: Notification) {
        store.panelOpen = false
        link?.invalidate()
        link=nil
        expansion.gate.moving=false
        step(0)
        panel.animates=true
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

@MainActor final class Expansion:ObservableObject {
    enum Mode { case quota, moving, usage }
    @Published var mode:Mode = .quota
    @Published var full=CGSize(width:1150,height:795)
    let gate=UsageTransition()
    @Published var loaded=false
}

// Both pages share one edge. Derive it from the actual size AppKit
// presents, even when the window server coalesces display-link ticks.
struct PageRail:Layout {
    let full:CGSize
    static let compact=CGSize(width:386,height:522)
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by:Self.compact)
    }
    func seam(_ width:CGFloat) -> CGFloat {
        let span=max(1,full.width-Self.compact.width)
        let remaining=min(1,max(0,(full.width-width)/span))
        return (Self.compact.width*remaining).rounded()
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout ()) {
        let x=bounds.minX+seam(bounds.width)
        subviews[0].place(at:CGPoint(x:x-Self.compact.width,y:bounds.minY),
                          anchor:.topLeading,proposal:ProposedViewSize(Self.compact))
        if subviews.count>1 {
            subviews[1].place(at:CGPoint(x:x,y:bounds.minY),
                              anchor:.topLeading,proposal:ProposedViewSize(full))
        }
    }
}

struct OrbitSurface:View {
    let store:Monitor
    @ObservedObject var expansion:Expansion
    let collapse:()->Void
    var body:some View {
        let size=expansion.full
        let mode=expansion.mode
        PageRail(full:size) {
            Panel(store:store)
                .clipped()
                .modifier(PageWave(gate:expansion.gate,usage:false))
                .allowsHitTesting(mode == .quota).accessibilityHidden(mode != .quota)
            if expansion.loaded {
                UsageDashboard(collapse:collapse,visible:mode == .usage,gate:expansion.gate)
                    .frame(width:max(920,size.width),height:max(630,size.height))
                    .scaleEffect(min(1,size.width/920,size.height/630),anchor:.top)
                    .frame(width:size.width,height:size.height,alignment:.top)
                    .clipped()
                    .modifier(PageWave(gate:expansion.gate,usage:true))
                    .allowsHitTesting(mode == .usage).accessibilityHidden(mode != .usage)
            }
        }
        .clipped()
        .background { OrbitBackdrop() }
    }
}
