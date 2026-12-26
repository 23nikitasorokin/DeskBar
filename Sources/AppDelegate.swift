import AppKit
import SwiftUI
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var detachedWindow: NSWindow?
    private lazy var viewModel = MonitorViewModel()
    private var eventMonitor: Any?
    private var cancellables = Set<AnyCancellable>()
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupPopover()
        setupMediaKeys()
        setupScreenObserver()
        setupViewModelObservation()
    }
    
    private func setupMediaKeys() {
        MediaKeyController.shared.start(with: viewModel)
    }
    
    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        
        if let button = statusItem?.button {
            if let image = NSImage(systemSymbolName: "display", accessibilityDescription: "LG Monitor Control") {
                image.isTemplate = true
                button.image = image
            } else {
                button.title = "🖥️"
            }
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }
    
    private func setupPopover() {
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = false // Prevent jerky resizing transitions
        
        let contentView = ContentView(
            viewModel: viewModel,
            onDetachWindow: { [weak self] in
                self?.detachToWindow()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
        
        let hostingController = NSHostingController(rootView: contentView)
        pop.contentViewController = hostingController
        pop.contentSize = NSSize(width: 340, height: 470)
        self.popover = pop
    }
    
    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem?.button else { return }
        
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp {
            showContextMenu(button)
            return
        }
        
        if let pop = popover {
            if pop.isShown {
                closePopover(sender)
            } else {
                showPopover(button)
            }
        }
    }
    
    private func setupScreenObserver() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(systemDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(systemDidWake),
            name: NSWorkspace.screensDidWakeNotification,
            object: nil
        )
    }
    
    @objc private func systemDidWake() {
        NSLog("[LGControl] System/screens woke up; refreshing displays and event tap.")
        viewModel.refreshDisplays()
        MediaKeyController.shared.handleWake()
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self else { return }
            self.viewModel.refreshDisplays()
            MediaKeyController.shared.handleWake()
        }
    }
    
    @objc private func screenParametersDidChange() {
        viewModel.refreshDisplays()
        MediaKeyController.shared.handleWake()
        
        // Re-check after 1.5 seconds in case display transport handshake was slightly delayed
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self, !self.viewModel.isConnected else { return }
            self.viewModel.refreshDisplays()
        }
    }
    
    private func setupViewModelObservation() {
        viewModel.$isConnected
            .combineLatest(viewModel.$selectedDisplay)
            .receive(on: RunLoop.main)
            .sink { [weak self] isConnected, selected in
                guard let self = self, let button = self.statusItem?.button else { return }
                if isConnected, let display = selected {
                    button.toolTip = "DeskBar: \(display.name)"
                } else {
                    button.toolTip = "DeskBar: No external monitor"
                }
            }
            .store(in: &cancellables)
    }
    
    private func showPopover(_ button: NSStatusBarButton) {
        viewModel.refreshDisplays()
        
        if let controller = popover?.contentViewController {
            let fit = controller.view.fittingSize
            if fit.width > 0 && fit.height > 0 {
                popover?.contentSize = fit
            }
        }
        
        popover?.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        
        if let popWindow = popover?.contentViewController?.view.window {
            popWindow.makeKey()
        }
        
        // Listen for clicks outside popover to dismiss
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            DispatchQueue.main.async {
                self?.closePopover(nil)
            }
        }
    }
    
    private func closePopover(_ sender: AnyObject?) {
        popover?.performClose(sender)
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }
    
    private func showContextMenu(_ button: NSStatusBarButton) {
        let menu = NSMenu()
        let monitorTitle = viewModel.isConnected
            ? (viewModel.selectedDisplay?.name ?? "LG Monitor")
            : "No external monitor"
        let monitorItem = NSMenuItem(title: "Display: \(monitorTitle)", action: nil, keyEquivalent: "")
        monitorItem.isEnabled = false
        menu.addItem(monitorItem)

        let yeelight = YeelightController.shared
        let lampTitle = yeelight.isConnected ? yeelight.lampIP : "Disconnected"
        let lampHeader = NSMenuItem(title: "Light Bar: \(lampTitle)", action: nil, keyEquivalent: "")
        lampHeader.isEnabled = false
        menu.addItem(lampHeader)

        menu.addItem(NSMenuItem.separator())

        let frontToggle = NSMenuItem(title: "Front Light", action: #selector(toggleFrontLight), keyEquivalent: "")
        frontToggle.state = yeelight.frontOn ? .on : .off
        menu.addItem(frontToggle)

        let backToggle = NSMenuItem(title: "Back Light", action: #selector(toggleBackLight), keyEquivalent: "")
        backToggle.state = yeelight.backOn ? .on : .off
        menu.addItem(backToggle)

        let modesItem = NSMenuItem(title: "Back Light Mode", action: nil, keyEquivalent: "")
        let modesMenu = NSMenu(title: "Back Light Mode")
        for mode in BackLightMode.allCases {
            let mItem = NSMenuItem(title: mode.rawValue, action: #selector(selectBackLightMode(_:)), keyEquivalent: "")
            mItem.representedObject = mode.rawValue
            mItem.state = (yeelight.backOn && yeelight.backMode == mode) ? .on : .off
            modesMenu.addItem(mItem)
        }
        modesItem.submenu = modesMenu
        menu.addItem(modesItem)

        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Open Floating Window", action: #selector(openFloatingWindow), keyEquivalent: "o"))
        menu.addItem(NSMenuItem(title: "Refresh Monitor & Lamp", action: #selector(refreshValues), keyEquivalent: "r"))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit DeskBar", action: #selector(quitApp), keyEquivalent: "q"))

        statusItem?.menu = menu
        button.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func toggleFrontLight() {
        let y = YeelightController.shared
        y.setFrontPower(!y.frontOn)
    }

    @objc private func toggleBackLight() {
        let y = YeelightController.shared
        y.setBackPower(!y.backOn)
    }

    @objc private func selectBackLightMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = BackLightMode(rawValue: raw) else { return }
        YeelightController.shared.setBackMode(mode)
    }

    @objc private func openFloatingWindow() {
        detachToWindow()
    }

    @objc private func refreshValues() {
        viewModel.refreshDisplays()
        YeelightController.shared.refresh()
    }
    
    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
    
    private func detachToWindow() {
        closePopover(nil)
        
        if let existing = detachedWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        
        let contentView = ContentView(
            viewModel: viewModel,
            onDetachWindow: nil,
            onQuit: {
                NSApp.terminate(nil)
            }
        )
        
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 470),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        
        window.center()
        window.title = "DeskBar"
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: contentView)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        
        self.detachedWindow = window
    }
}
