import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = RenderQueueModel()
    let bridge = BrowserBridge()
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var detailsWindow: NSWindow?
    private var subscriptions = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        bridge.rendererStatus = { [weak self] in
            ["blenderAvailable": self?.model.blender.executableURL != nil,
             "rendering": self?.model.isRendering ?? false]
        }
        bridge.submitJob = { [weak self] url, manifest, destination, denoise, adaptive in
            guard let self else { throw CocoaError(.userCancelled) }
            return try self.model.acceptBrowserJob(at: url, manifest: manifest,
                outputDirectory: destination, denoise: denoise, adaptive: adaptive)
        }
        bridge.jobStatus = { [weak self] in self?.model.browserJobStatus($0) }
        bridge.cancelJob = { [weak self] in self?.model.cancelBrowserJob($0) ?? false }
        bridge.revealJob = { [weak self] in self?.model.revealBrowserJob($0) ?? false }
        bridge.start()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "cube.transparent", accessibilityDescription: "Drop & View Render")
            button.toolTip = "Drop & View Render — click or drop a scene"
            let target = StatusDropTarget(frame: button.bounds)
            target.autoresizingMask = [.width, .height]
            target.onClick = { [weak self] in self?.togglePanel() }
            target.onFiles = { [weak self] urls in self?.model.add(urls); self?.showPanel() }
            button.addSubview(target)
        }
        popover.behavior = .transient
        popover.contentSize = NSSize(width: 420, height: 640)
        popover.contentViewController = NSHostingController(rootView:
            MenuPanelView(showDetails: { [weak self] in self?.showDetails() })
                .environmentObject(model).environmentObject(bridge))
        model.$isRendering.combineLatest(model.$preparingBlenderJobID)
            .sink { [weak self] rendering, preparing in
                self?.statusItem?.button?.image = NSImage(
                    systemSymbolName: rendering ? "circle.dotted.circle.fill" : preparing != nil ? "shippingbox" : "cube.transparent",
                    accessibilityDescription: rendering ? "Rendering" : "Drop & View Render")
            }.store(in: &subscriptions)
        // File-open events can arrive before applicationDidFinishLaunching.
        if !model.jobs.isEmpty { showPanel() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        model.add(urls)
        showPanel()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return false
    }

    private func togglePanel() {
        if popover.isShown { popover.performClose(nil) } else { showPanel() }
    }

    private func showPanel() {
        guard let button = statusItem?.button else { return }
        NSApp.activate(ignoringOtherApps: true)
        if !popover.isShown { popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY) }
        popover.contentViewController?.view.window?.makeKey()
    }

    private func showDetails() {
        popover.performClose(nil)
        if detailsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 720),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "Drop & View Render — Scene Settings"
            window.minSize = NSSize(width: 900, height: 620)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: ContentView().environmentObject(model).environmentObject(bridge))
            window.center()
            detailsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        detailsWindow?.makeKeyAndOrderFront(nil)
    }

    func applicationWillTerminate(_ notification: Notification) { bridge.stop() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.isRendering || model.preparingBlenderJobID != nil else { return .terminateNow }
        model.stopForApplicationTermination { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

/// The status icon is also a file-drop destination, including when the panel is closed.
private final class StatusDropTarget: NSView {
    var onClick: (() -> Void)?
    var onFiles: (([URL]) -> Void)?
    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func mouseDown(with event: NSEvent) { onClick?() }
    private func files(_ sender: NSDraggingInfo) -> [URL] {
        (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
            .filter { ["dvrender", "glb"].contains($0.pathExtension.lowercased()) }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { files(sender).isEmpty ? [] : .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = files(sender)
        guard !urls.isEmpty else { return false }
        onFiles?(urls)
        return true
    }
}

@main
struct DropViewRenderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    var body: some Scene {
        Settings { EmptyView() }
    }
}
