import AppKit
import CoreGraphics
import Combine

final class MediaKeyController: ObservableObject {
    static let shared = MediaKeyController()
    
    @Published var isEnabled: Bool = false
    @Published var isTrusted: Bool = false
    
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tapRunLoop: CFRunLoop?
    private let tapQueue = DispatchQueue(label: "com.user.LGControl.MediaKeyTap", qos: .userInteractive)
    private var permissionTimer: Timer?
    private weak var viewModel: MonitorViewModel?
    private var connectionCancellable: AnyCancellable?
    private var displaysCancellable: AnyCancellable?
    private var isExternalMonitorConnected: Bool = false
    private var cachedDisplays: [DDCDisplay] = []
    private var tapGeneration: Int = 0
    private var didPromptForAccessibility: Bool = false
    
    private init() {
        self.isTrusted = Self.isAccessibilityTrusted()
    }
    
    @MainActor
    func start(with viewModel: MonitorViewModel) {
        self.viewModel = viewModel
        self.isTrusted = Self.isAccessibilityTrusted()
        self.isExternalMonitorConnected = viewModel.isConnected
        self.cachedDisplays = viewModel.displays
        
        displaysCancellable?.cancel()
        displaysCancellable = viewModel.$displays
            .receive(on: DispatchQueue.main)
            .sink { [weak self] displays in
                self?.cachedDisplays = displays
            }
        
        connectionCancellable?.cancel()
        connectionCancellable = viewModel.$isConnected
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] connected in
                guard let self = self else { return }
                self.isExternalMonitorConnected = connected
                if connected {
                    NSLog("[LGControl] External monitor connected. Enabling media key event tap.")
                    self.activateIfTrusted()
                } else {
                    NSLog("[LGControl] No external monitor connected. Disabling event tap for native macOS keys.")
                    self.stop()
                }
            }
    }
    
    @MainActor
    func handleWake() {
        self.isTrusted = Self.isAccessibilityTrusted()
        self.isExternalMonitorConnected = viewModel?.isConnected ?? false
        guard isExternalMonitorConnected else { return }
        guard self.isTrusted else {
            activateIfTrusted()
            return
        }
        if let tap = eventTap, CFMachPortIsValid(tap) {
            CGEvent.tapEnable(tap: tap, enable: true)
            if !CGEvent.tapIsEnabled(tap: tap) {
                NSLog("[LGControl] Event tap stayed disabled after wake; recreating.")
                setupEventTap()
            }
        } else {
            NSLog("[LGControl] Event tap invalid or missing after wake; recreating.")
            setupEventTap()
        }
    }
    
    @MainActor
    private func activateIfTrusted() {
        guard isExternalMonitorConnected else { return }
        self.isTrusted = Self.isAccessibilityTrusted()
        if self.isTrusted {
            setupEventTap()
        } else {
            if !didPromptForAccessibility {
                didPromptForAccessibility = true
                Self.requestAccessibilityPermission()
            }
            startPermissionPolling()
        }
    }
    
    func stop() {
        permissionTimer?.invalidate()
        permissionTimer = nil
        
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            if let runLoop = tapRunLoop {
                CFRunLoopRemoveSource(runLoop, source, .commonModes)
            }
            runLoopSource = nil
        }
        if let runLoop = tapRunLoop {
            CFRunLoopStop(runLoop)
            tapRunLoop = nil
        }
        eventTap = nil
        
        Task { @MainActor in
            self.isEnabled = false
        }
    }
    
    static func isAccessibilityTrusted() -> Bool {
        return AXIsProcessTrusted()
    }
    
    static func requestAccessibilityPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
    
    static func openAccessibilitySettings() {
        requestAccessibilityPermission()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
    
    private func startPermissionPolling() {
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if Self.isAccessibilityTrusted() {
                self.permissionTimer?.invalidate()
                self.permissionTimer = nil
                Task { @MainActor in
                    self.isTrusted = true
                    if self.isExternalMonitorConnected {
                        self.setupEventTap()
                    }
                }
            }
        }
    }
    
    private func setupEventTap() {
        stop()
        
        // Listen to both KeyDown and NX_SYSDEFINED (media keys)
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << 14)
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        
        let callback: CGEventTapCallBack = { proxy, type, event, refcon in
            guard let refcon = refcon else { return Unmanaged.passUnretained(event) }
            let controller = Unmanaged<MediaKeyController>.fromOpaque(refcon).takeUnretainedValue()
            return controller.handleEvent(proxy: proxy, type: type, event: event)
        }
        
        var tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: selfPtr
        )
        
        if tap == nil {
            NSLog("[LGControl] .cgSessionEventTap unavailable, falling back to .cghidEventTap...")
            tap = CGEvent.tapCreate(
                tap: .cghidEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: callback,
                userInfo: selfPtr
            )
        }
        
        guard let finalTap = tap else {
            NSLog("[LGControl] ❌ Failed to create CGEvent tap for media keys")
            return
        }
        
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, finalTap, 0) else {
            NSLog("[LGControl] ❌ Failed to create run loop source for media keys")
            return
        }
        
        self.eventTap = finalTap
        self.runLoopSource = source
        tapGeneration &+= 1
        let gen = tapGeneration
        
        // Run event tap on dedicated user-interactive queue to prevent UI stalls
        tapQueue.async { [weak self] in
            guard let self = self else { return }
            let currentRL = CFRunLoopGetCurrent()
            self.tapRunLoop = currentRL
            CFRunLoopAddSource(currentRL, source, .commonModes)
            CGEvent.tapEnable(tap: finalTap, enable: true)
            
            Task { @MainActor [weak self] in
                guard let self = self, self.tapGeneration == gen else { return }
                self.isEnabled = true
                self.isTrusted = true
                NSLog("[LGControl] ✅ MediaKeyController active: listening for brightness keys on mouse display")
            }
            
            CFRunLoopRun()
            
            // Clean up if this runloop exited
            CFRunLoopRemoveSource(currentRL, source, .commonModes)
            if self.tapGeneration == gen {
                self.tapRunLoop = nil
            }
        }
    }
    
    fileprivate func reEnableTap() {
        guard let tap = eventTap else { return }
        if !CFMachPortIsValid(tap) {
            Task { @MainActor [weak self] in
                guard let self = self, self.isExternalMonitorConnected else { return }
                self.setupEventTap()
            }
            return
        }
        CGEvent.tapEnable(tap: tap, enable: true)
    }
    
    fileprivate func handleEvent(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // Handle timeout / auto-reenable
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            NSLog("[LGControl] Event tap disabled (%u); re-enabling.", type.rawValue)
            if isExternalMonitorConnected {
                reEnableTap()
            }
            return Unmanaged.passUnretained(event)
        }
        
        // No external monitor connected: let macOS handle ALL keys natively
        guard isExternalMonitorConnected else {
            return Unmanaged.passUnretained(event)
        }
        
        var isBrightnessUp = false
        var isBrightnessDown = false
        var isVolumeUp = false
        var isVolumeDown = false
        var isMute = false
        var isKeyDown = false
        
        if type.rawValue == 14 { // NX_SYSDEFINED
            guard let nsEvent = NSEvent(cgEvent: event), nsEvent.subtype.rawValue == 8 else {
                return Unmanaged.passUnretained(event)
            }
            
            let data1 = nsEvent.data1
            let keyCode = Int((data1 & 0xFFFF0000) >> 16)
            let keyFlags = (data1 & 0x0000FFFF)
            let keyState = (keyFlags & 0xFF00) >> 8
            isKeyDown = (keyState == 0x0A)
            
            switch keyCode {
            case 2: // NX_KEYTYPE_BRIGHTNESS_UP
                isBrightnessUp = true
            case 3: // NX_KEYTYPE_BRIGHTNESS_DOWN
                isBrightnessDown = true
            case 0: // NX_KEYTYPE_SOUND_UP
                isVolumeUp = true
            case 1: // NX_KEYTYPE_SOUND_DOWN
                isVolumeDown = true
            case 7: // NX_KEYTYPE_MUTE
                isMute = true
            default:
                return Unmanaged.passUnretained(event)
            }
        } else if type == .keyDown {
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            let isFnHeld = event.flags.contains(.maskSecondaryFn)
            isKeyDown = true
            
            // Dedicated hardware brightness keys always work when monitor is connected.
            // F1/F2/F10/F11/F12/F14/F15 ONLY trigger media actions when Fn is NOT held —
            // holding Fn keeps them as standard function keys.
            switch code {
            case 144: // Dedicated Brightness Up
                isBrightnessUp = true
            case 145: // Dedicated Brightness Down
                isBrightnessDown = true
            case 113 where !isFnHeld, 120 where !isFnHeld: // F15 / F2 Brightness Up (without Fn)
                isBrightnessUp = true
            case 107 where !isFnHeld, 122 where !isFnHeld: // F14 / F1 Brightness Down (without Fn)
                isBrightnessDown = true
            case 111 where !isFnHeld: // F12 Sound Up (without Fn)
                isVolumeUp = true
            case 103 where !isFnHeld: // F11 Sound Down (without Fn)
                isVolumeDown = true
            case 109 where !isFnHeld: // F10 Mute (without Fn)
                isMute = true
            default:
                return Unmanaged.passUnretained(event)
            }
        } else {
            return Unmanaged.passUnretained(event)
        }
        
        guard isBrightnessUp || isBrightnessDown || isVolumeUp || isVolumeDown || isMute else {
            return Unmanaged.passUnretained(event)
        }
        
        // Find which screen currently contains the mouse pointer
        let mouseLoc = NSEvent.mouseLocation
        let screens = NSScreen.screens
        guard let mouseScreen = screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }) ?? NSScreen.main else {
            return Unmanaged.passUnretained(event)
        }
        
        let allDisplays = self.cachedDisplays
        guard !allDisplays.isEmpty else {
            return Unmanaged.passUnretained(event)
        }
        let mouseDisplay = allDisplays.first(where: { $0.displayID == Self.displayID(of: mouseScreen) && $0.isExternal })
        
        let activeScreen: NSScreen
        let targetDisplay: DDCDisplay
        if isVolumeUp || isVolumeDown || isMute {
            // Volume follows the active sound output, not the cursor. Only drive DDC volume
            // when sound is playing through a monitor; otherwise let macOS handle it natively
            // (built-in speakers, wired/Bluetooth headphones, AirPlay, ...).
            guard let audioDisplay = AudioOutput.outputDisplay(among: allDisplays, fallback: mouseDisplay) else {
                return Unmanaged.passUnretained(event)
            }
            targetDisplay = audioDisplay
            activeScreen = screens.first(where: { Self.displayID(of: $0) == audioDisplay.displayID }) ?? mouseScreen
        } else {
            // Brightness follows the cursor. Built-in or non-DDC screen: let macOS handle it natively!
            guard let mouseDisplay = mouseDisplay else {
                return Unmanaged.passUnretained(event)
            }
            targetDisplay = mouseDisplay
            activeScreen = mouseScreen
        }
        
        // If it's a key release (up), consume it so macOS doesn't get confused
        if !isKeyDown {
            return nil
        }
        
        // Determine step size (Fine adjustment if Shift + Option is held)
        let flags = event.flags
        let isFine = flags.contains(.maskShift) && flags.contains(.maskAlternate)
        let step: Double = isFine ? 1.25 : 5.0
        
        if isBrightnessUp {
            handleBrightnessChange(on: activeScreen, display: targetDisplay, delta: step)
            return nil // Consume event! Prevents macOS from modifying built-in screen.
        } else if isBrightnessDown {
            handleBrightnessChange(on: activeScreen, display: targetDisplay, delta: -step)
            return nil // Consume event!
        } else if isVolumeUp {
            handleVolumeChange(on: activeScreen, display: targetDisplay, delta: step)
            return nil // Consume event!
        } else if isVolumeDown {
            handleVolumeChange(on: activeScreen, display: targetDisplay, delta: -step)
            return nil // Consume event!
        } else if isMute {
            handleMuteToggle(on: activeScreen, display: targetDisplay)
            return nil // Consume event!
        }
        
        return Unmanaged.passUnretained(event)
    }
    
    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID {
        return screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
    }
    
    private func handleBrightnessChange(on screen: NSScreen, display: DDCDisplay, delta: Double) {
        Task { @MainActor in
            guard let vm = self.viewModel else { return }
            
            if vm.selectedDisplay?.displayID != display.displayID {
                vm.selectDisplay(display)
            }
            
            vm.adjustBrightness(by: delta)
            OSDController.shared.show(
                on: screen,
                type: .brightness,
                value: vm.brightness,
                monitorName: display.name
            )
        }
    }
    
    private func handleVolumeChange(on screen: NSScreen, display: DDCDisplay, delta: Double) {
        Task { @MainActor in
            guard let vm = self.viewModel else { return }
            
            if vm.selectedDisplay?.displayID != display.displayID {
                vm.selectDisplay(display)
            }
            
            vm.adjustVolume(by: delta)
            OSDController.shared.show(
                on: screen,
                type: .volume,
                value: vm.volume,
                monitorName: display.name
            )
        }
    }
    
    private func handleMuteToggle(on screen: NSScreen, display: DDCDisplay) {
        Task { @MainActor in
            guard let vm = self.viewModel else { return }
            
            if vm.selectedDisplay?.displayID != display.displayID {
                vm.selectDisplay(display)
            }
            
            vm.toggleMute()
            OSDController.shared.show(
                on: screen,
                type: .volume,
                value: vm.isMuted ? 0 : vm.volume,
                monitorName: display.name
            )
        }
    }
}
