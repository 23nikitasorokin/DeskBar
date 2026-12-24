import Foundation
import SwiftUI
import Darwin
import Network

enum BackLightMode: String, CaseIterable, Identifiable {
    case staticColor = "Static Color"
    case screenSync = "Screen Sync"
    case musicSync = "Music Sync"
    case rainbow = "Rainbow Flow"
    case sunset = "Sunset Glow"
    case ocean = "Ocean Calm"
    case neon = "Cyber Neon"
    case breath = "Warm Breath"

    var id: String { rawValue }

    var isColorFlow: Bool {
        flowExpression != nil
    }

    /// Yeelight `bg_start_cf` tuple string: `duration_ms,mode(1=rgb),value,brightness`
    var flowExpression: String? {
        switch self {
        case .staticColor, .screenSync, .musicSync:
            return nil
        case .rainbow:
            return "2600,1,16711680,100,2600,1,16753920,100,2600,1,65280,100,2600,1,65535,100,2600,1,255,100,2600,1,10027263,100"
        case .sunset:
            return "3400,1,16734720,90,3400,1,16724787,80,3400,1,16719980,75,3400,1,16748800,85"
        case .ocean:
            return "3600,1,1049420,85,3600,1,1029090,80,3600,1,65450,70,3600,1,2697420,75"
        case .neon:
            return "2200,1,10027263,95,2200,1,16711860,90,2200,1,1212671,95,2200,1,65535,85"
        case .breath:
            return "2800,1,16744448,95,2800,1,16737280,22"
        }
    }
}

struct YeelightDiscovered {
    let ip: String
    let port: UInt16
    let id: String
    let model: String
    let name: String
}

/// Persistent low-latency TCP client for Yeelight LAN Control (port 55443).
/// Keeps one socket open with TCP_NODELAY so slider drags respond in <5ms instead
/// of opening/closing dozens of TCP connections per second.
private final class YeelightSocket: @unchecked Sendable {
    private var fd: Int32 = -1
    private var connectedIP: String = ""
    private var connectedPort: UInt16 = 55443

    func disconnect() {
        if fd >= 0 {
            close(fd)
            fd = -1
        }
        connectedIP = ""
    }

    private func ensureConnected(ip: String, port: UInt16) -> Bool {
        if fd >= 0 && connectedIP == ip && connectedPort == port {
            return true
        }
        disconnect()

        let sock = socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else { return false }

        var noDelay: Int32 = 1
        setsockopt(sock, IPPROTO_TCP, TCP_NODELAY, &noDelay, socklen_t(MemoryLayout<Int32>.size))
        var noSigPipe: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        _ = ip.withCString { inet_pton(AF_INET, $0, &addr.sin_addr) }

        let flags = fcntl(sock, F_GETFL, 0)
        _ = fcntl(sock, F_SETFL, flags | O_NONBLOCK)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if rc != 0 && errno != EINPROGRESS {
            close(sock)
            return false
        }
        var pfd = pollfd(fd: sock, events: Int16(POLLOUT), revents: 0)
        guard poll(&pfd, 1, 550) > 0 else {
            close(sock)
            return false
        }
        var soErr: Int32 = 0
        var soLen = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(sock, SOL_SOCKET, SO_ERROR, &soErr, &soLen)
        guard soErr == 0 else {
            close(sock)
            return false
        }
        _ = fcntl(sock, F_SETFL, flags)

        var tv = timeval(tv_sec: 0, tv_usec: 600_000)
        setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        fd = sock
        connectedIP = ip
        connectedPort = port
        return true
    }

    private func drainIncomingNonBlocking() {
        guard fd >= 0 else { return }
        var buf = [UInt8](repeating: 0, count: 2048)
        while true {
            let n = recv(fd, &buf, buf.count, MSG_DONTWAIT)
            if n <= 0 { break }
        }
    }

    @discardableResult
    func sendCommand(ip: String, port: UInt16, id: Int, method: String, params: [Any], waitForReply: Bool) -> String? {
        for attempt in 0..<2 {
            guard ensureConnected(ip: ip, port: port) else { return nil }
            if !waitForReply {
                drainIncomingNonBlocking()
            }

            let obj: [String: Any] = ["id": id, "method": method, "params": params]
            guard var payload = try? JSONSerialization.data(withJSONObject: obj) else { return nil }
            payload.append(contentsOf: [0x0D, 0x0A])

            let sent = payload.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, payload.count, 0) }
            if sent != payload.count {
                disconnect()
                if attempt == 0 { continue }
                return nil
            }

            guard waitForReply else { return "ok" }

            var acc = [UInt8]()
            var buf = [UInt8](repeating: 0, count: 2048)
            let deadline = Date().addingTimeInterval(0.9)
            while Date() < deadline {
                while let idx = acc.indices.dropLast().first(where: { acc[$0] == 0x0D && acc[$0 + 1] == 0x0A }) {
                    let line = String(decoding: acc[0..<idx], as: UTF8.self)
                    acc.removeFirst(idx + 2)
                    if let d = line.data(using: .utf8),
                       let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                       let replyId = json["id"] as? Int,
                       replyId == id {
                        return line
                    }
                }
                let n = recv(fd, &buf, buf.count, 0)
                if n == 0 {
                    disconnect()
                    break
                } else if n < 0 {
                    if errno == EAGAIN || errno == EWOULDBLOCK { break }
                    disconnect()
                    break
                }
                acc.append(contentsOf: buf[0..<n])
                if acc.count > 32768 { break }
            }
            if fd < 0 && attempt == 0 { continue }
            return nil
        }
        return nil
    }
}

@MainActor
final class YeelightController: ObservableObject {
    static let shared = YeelightController()

    @Published var isConnected: Bool = false
    @Published var isScanning: Bool = false
    @Published var lampName: String = "Yeelight Light Bar"
    @Published var lampIP: String = ""
    @Published var statusText: String = "Searching..."
    @Published var editingIP: Bool = false
    @Published var ipDraft: String = ""

    // Front (main) lamp state
    @Published var frontOn: Bool = false
    @Published var frontBrightness: Double = 60
    @Published var frontColorTemp: Double = 4000 // 2700K..6500K

    // Back (ambient RGB) lamp state
    @Published var backOn: Bool = false
    @Published var backBrightness: Double = 60
    @Published var backHue: Double = 0.08 // 0..1 HSV hue
    @Published var backColor: Color = Color(hue: 0.08, saturation: 1.0, brightness: 1.0)
    @Published var backMode: BackLightMode = .staticColor

    private let ioQueue = DispatchQueue(label: "com.user.LGControl.YeelightIO", qos: .userInitiated)
    private let socketClient = YeelightSocket()
    private var lastPort: UInt16 = 55443
    private var msgId: Int = 1
    private var pendingWork: [String: DispatchWorkItem] = [:]
    private var lastSendAt: [String: CFTimeInterval] = [:]
    private var permissionBrowser: NWBrowser?
    private let syncEngine = YeelightSyncEngine()

    private let savedIPKey = "yeelight.lastIP"
    private let savedPortKey = "yeelight.lastPort"

    private init() {
        syncEngine.onColorUpdate = { [weak self] color in
            self?.backColor = color
        }
        syncEngine.onStatusChange = { [weak self] msg in
            if let msg = msg, msg.contains("Allow") {
                self?.statusText = msg
            } else if let ip = self?.lampIP, !ip.isEmpty {
                self?.statusText = ip
            }
        }

        triggerLocalNetworkPermission()

        var savedIP = UserDefaults.standard.string(forKey: savedIPKey) ?? ""
        if savedIP.isEmpty,
           let ybDefaults = UserDefaults(suiteName: "com.vfi.yeelightbar"),
           let ybIP = ybDefaults.string(forKey: "selectedDeviceIP"),
           !ybIP.isEmpty {
            savedIP = ybIP
            UserDefaults.standard.set(ybIP, forKey: savedIPKey)
        }

        let savedPort = UserDefaults.standard.integer(forKey: savedPortKey)
        self.lastPort = savedPort > 0 ? UInt16(savedPort) : 55443

        if !savedIP.isEmpty {
            self.lampIP = savedIP
            self.statusText = "Connecting…"
            fetchState(ip: savedIP, port: self.lastPort, fallbackDiscoverOnFail: true)
        } else {
            discover()
        }
    }

    func triggerLocalNetworkPermission() {
        permissionBrowser?.cancel()
        let params = NWParameters()
        params.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: "_yeelight._tcp", domain: nil), using: params)
        browser.stateUpdateHandler = { [weak self] state in
            if case .waiting = state {
                DispatchQueue.main.async {
                    self?.statusText = "Allow Local Network"
                }
            }
        }
        browser.start(queue: ioQueue)
        permissionBrowser = browser
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) { [weak self] in
            self?.permissionBrowser?.cancel()
            self?.permissionBrowser = nil
        }
    }

    func setManualIP(_ rawIP: String) {
        let trimmed = rawIP.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lampIP = trimmed
        lastPort = 55443
        UserDefaults.standard.set(trimmed, forKey: savedIPKey)
        UserDefaults.standard.set(55443, forKey: savedPortKey)
        statusText = "Connecting…"
        let client = socketClient
        ioQueue.async {
            client.disconnect()
        }
        fetchState(ip: trimmed, port: 55443, fallbackDiscoverOnFail: false)
    }

    func discover() {
        guard !isScanning else { return }
        triggerLocalNetworkPermission()
        isScanning = true
        statusText = "Scanning…"
        let fallbackIP = self.lampIP
        let fallbackPort = self.lastPort

        ioQueue.async { [weak self] in
            var devices = Self.ssdpDiscover(timeout: 1.6, retries: 2)
            if devices.isEmpty {
                devices = Self.subnetScan(port: 55443, timeoutMs: 220)
            }
            let chosen = devices.first(where: {
                let m = $0.model.lowercased()
                return m.contains("lamp") || m.contains("ceil") || m.contains("bar")
            }) ?? devices.first

            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isScanning = false
                if let dev = chosen {
                    self.lampIP = dev.ip
                    self.lastPort = dev.port
                    self.lampName = dev.name.isEmpty ? "Yeelight Light Bar" : dev.name
                    UserDefaults.standard.set(dev.ip, forKey: self.savedIPKey)
                    UserDefaults.standard.set(Int(dev.port), forKey: self.savedPortKey)
                    self.fetchState(ip: dev.ip, port: dev.port, fallbackDiscoverOnFail: false)
                } else if !fallbackIP.isEmpty {
                    self.statusText = "Unreachable"
                    self.isConnected = false
                    self.fetchState(ip: fallbackIP, port: fallbackPort, fallbackDiscoverOnFail: false)
                } else {
                    self.isConnected = false
                    self.statusText = "Not found"
                }
            }
        }
    }

    func refresh() {
        if !lampIP.isEmpty {
            fetchState(ip: lampIP, port: lastPort, fallbackDiscoverOnFail: true)
        } else {
            discover()
        }
    }

    private func fetchState(ip: String, port: UInt16, fallbackDiscoverOnFail: Bool) {
        let reqId = nextId()
        let client = socketClient
        ioQueue.async { [weak self] in
            let reply = client.sendCommand(
                ip: ip,
                port: port,
                id: reqId,
                method: "get_prop",
                params: ["power", "bright", "ct", "bg_power", "bg_bright", "bg_rgb"],
                waitForReply: true
            )
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard let reply = reply,
                      let data = reply.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let result = obj["result"] as? [Any],
                      result.count >= 6 else {
                    self.isConnected = false
                    self.statusText = "Unreachable"
                    if fallbackDiscoverOnFail && !self.isScanning {
                        self.discover()
                    }
                    return
                }
                self.isConnected = true
                self.lampIP = ip
                self.statusText = ip
                if let p = result[0] as? String { self.frontOn = (p == "on") }
                if let b = result[1] as? String, let v = Double(b) { self.frontBrightness = max(1, min(100, v)) }
                if let c = result[2] as? String, let v = Double(c) { self.frontColorTemp = max(2700, min(6500, v)) }
                if let bp = result[3] as? String { self.backOn = (bp == "on") }
                if let bb = result[4] as? String, let v = Double(bb) { self.backBrightness = max(1, min(100, v)) }
                if let rgbStr = result[5] as? String, let rgb = Int(rgbStr) {
                    let r = Double((rgb >> 16) & 0xFF) / 255.0
                    let g = Double((rgb >> 8) & 0xFF) / 255.0
                    let b = Double(rgb & 0xFF) / 255.0
                    let ns = NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
                    var h: CGFloat = 0, s: CGFloat = 0, br: CGFloat = 0, a: CGFloat = 0
                    ns.getHue(&h, saturation: &s, brightness: &br, alpha: &a)
                    self.backHue = Double(h)
                    self.backColor = Color(hue: Double(h), saturation: 1.0, brightness: 1.0)
                }
            }
        }
    }

    // MARK: - Front Lamp Controls

    func setFrontPower(_ on: Bool) {
        frontOn = on
        send(method: "set_power", params: [on ? "on" : "off", "smooth", 150])
    }

    func setFrontBrightness(_ value: Double) {
        let clamped = max(1, min(100, value))
        frontBrightness = clamped
        if !frontOn {
            frontOn = true
            send(method: "set_power", params: ["on", "smooth", 120])
        }
        sendRateLimited(key: "frontBright", method: "set_bright", params: [Int(clamped.rounded()), "smooth", 80])
    }

    func adjustFrontBrightness(by delta: Double) {
        setFrontBrightness(frontBrightness + delta)
    }

    func setFrontColorTemp(_ kelvin: Double) {
        let clamped = max(2700, min(6500, kelvin))
        frontColorTemp = clamped
        if !frontOn {
            frontOn = true
            send(method: "set_power", params: ["on", "smooth", 120])
        }
        sendRateLimited(key: "frontCT", method: "set_ct_abx", params: [Int(clamped.rounded()), "smooth", 80])
    }

    // MARK: - Back Lamp (Ambient RGB) Controls

    func setBackPower(_ on: Bool) {
        backOn = on
        if !on {
            syncEngine.stop()
            backMode = .staticColor
        }
        send(method: "bg_set_power", params: [on ? "on" : "off", "smooth", 150])
    }

    func setBackMode(_ mode: BackLightMode) {
        let wasFlow = backMode.isColorFlow
        backMode = mode
        guard !lampIP.isEmpty else { return }
        if !backOn {
            backOn = true
            send(method: "bg_set_power", params: ["on", "smooth", 140])
        }
        switch mode {
        case .screenSync:
            syncEngine.start(mode: .screen, ip: lampIP, port: lastPort)
        case .musicSync:
            syncEngine.start(mode: .music, ip: lampIP, port: lastPort)
        case .staticColor:
            syncEngine.stop()
            if wasFlow {
                send(method: "bg_stop_cf", params: [])
            }
            let rgb = Self.rgbIntFromHue(backHue)
            send(method: "bg_set_rgb", params: [rgb, "smooth", 120])
        default:
            syncEngine.stop()
            if let expr = mode.flowExpression {
                send(method: "bg_start_cf", params: [0, 1, expr])
            }
        }
    }

    func setBackBrightness(_ value: Double) {
        let clamped = max(1, min(100, value))
        backBrightness = clamped
        if !backOn {
            backOn = true
            send(method: "bg_set_power", params: ["on", "smooth", 120])
        }
        sendRateLimited(key: "backBright", method: "bg_set_bright", params: [Int(clamped.rounded()), "smooth", 80])
    }

    func adjustBackBrightness(by delta: Double) {
        setBackBrightness(backBrightness + delta)
    }

    func setBackHue(_ hue: Double) {
        let clamped = max(0, min(1, hue))
        let wasFlow = backMode.isColorFlow
        let wasSync = (backMode == .screenSync || backMode == .musicSync)
        if wasSync { syncEngine.stop() }
        backMode = .staticColor
        backHue = clamped
        backColor = Color(hue: clamped, saturation: 1.0, brightness: 1.0)
        if !backOn {
            backOn = true
            send(method: "bg_set_power", params: ["on", "smooth", 120])
        }
        if wasFlow {
            send(method: "bg_stop_cf", params: [])
        }
        let rgb = Self.rgbIntFromHue(clamped)
        sendRateLimited(key: "backRGB", method: "bg_set_rgb", params: [rgb, "smooth", 60])
    }

    func setBackColor(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .white
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ns.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        setBackHue(Double(h))
    }

    // MARK: - Networking Helpers

    private func nextId() -> Int {
        let id = msgId
        msgId &+= 1
        if msgId < 0 { msgId = 1 }
        return id
    }

    private func send(method: String, params: [Any]) {
        guard !lampIP.isEmpty else { return }
        let ip = lampIP
        let port = lastPort
        let id = nextId()
        let client = socketClient
        ioQueue.async { [weak self] in
            let ok = client.sendCommand(ip: ip, port: port, id: id, method: method, params: params, waitForReply: false) != nil
            if ok {
                DispatchQueue.main.async {
                    self?.isConnected = true
                    self?.statusText = ip
                }
            }
        }
    }

    /// Leading + trailing throttle (~22 Hz): sends immediately if >45ms passed since last send,
    /// and always flushes the final value the user stops on so the lamp never misses it.
    private func sendRateLimited(key: String, method: String, params: [Any], interval: CFTimeInterval = 0.045) {
        let now = CACurrentMediaTime()
        let last = lastSendAt[key] ?? 0
        pendingWork[key]?.cancel()

        if now - last >= interval {
            lastSendAt[key] = now
            send(method: method, params: params)
        } else {
            let delay = max(0.015, interval - (now - last))
            let work = DispatchWorkItem { [weak self] in
                self?.lastSendAt[key] = CACurrentMediaTime()
                self?.send(method: method, params: params)
            }
            pendingWork[key] = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private static func rgbIntFromHue(_ hue: Double) -> Int {
        let ns = NSColor(calibratedHue: CGFloat(hue), saturation: 1.0, brightness: 1.0, alpha: 1.0)
            .usingColorSpace(.sRGB) ?? .red
        let r = max(0, min(255, Int((ns.redComponent * 255).rounded())))
        let g = max(0, min(255, Int((ns.greenComponent * 255).rounded())))
        let b = max(0, min(255, Int((ns.blueComponent * 255).rounded())))
        return max(1, (r << 16) | (g << 8) | b)
    }

    nonisolated private static func localIPv4Subnets() -> [String] {
        var prefixes: [String] = []
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0 else { return [] }
        defer { freeifaddrs(ifap) }
        var p = ifap
        while let cur = p {
            defer { p = cur.pointee.ifa_next }
            let flags = Int32(cur.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0,
                  let sa = cur.pointee.ifa_addr,
                  sa.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            let parts = ip.split(separator: ".")
            if parts.count == 4 && parts[0] != "169" {
                let prefix = "\(parts[0]).\(parts[1]).\(parts[2])."
                if !prefixes.contains(prefix) { prefixes.append(prefix) }
            }
        }
        return prefixes
    }

    nonisolated private static func subnetScan(port: UInt16 = 55443, timeoutMs: Int32 = 220) -> [YeelightDiscovered] {
        var hosts: [String] = []
        for prefix in localIPv4Subnets() {
            for h in 1...254 { hosts.append("\(prefix)\(h)") }
        }
        guard !hosts.isEmpty else { return [] }
        var found: [YeelightDiscovered] = []
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: hosts.count) { idx in
            let ip = hosts[idx]
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { return }
            defer { close(fd) }
            let flags = fcntl(fd, F_GETFL, 0)
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            _ = ip.withCString { inet_pton(AF_INET, $0, &addr.sin_addr) }
            let rc = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if rc != 0 && errno != EINPROGRESS { return }
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            guard poll(&pfd, 1, timeoutMs) > 0 else { return }
            var soErr: Int32 = 0
            var soLen = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(fd, SOL_SOCKET, SO_ERROR, &soErr, &soLen)
            guard soErr == 0 else { return }
            lock.lock()
            found.append(YeelightDiscovered(ip: ip, port: port, id: ip, model: "lamp", name: "Yeelight Light Bar"))
            lock.unlock()
        }
        return found
    }

    nonisolated private static func ssdpDiscover(timeout: Double = 1.6, retries: Int = 2) -> [YeelightDiscovered] {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return [] }
        defer { close(fd) }

        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var ttl: Int32 = 2
        setsockopt(fd, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 0, tv_usec: 200_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var local = sockaddr_in()
        local.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        local.sin_family = sa_family_t(AF_INET)
        local.sin_port = 0
        local.sin_addr.s_addr = 0
        _ = withUnsafePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        var grp = sockaddr_in()
        grp.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        grp.sin_family = sa_family_t(AF_INET)
        grp.sin_port = UInt16(1982).bigEndian
        _ = "239.255.255.250".withCString { inet_pton(AF_INET, $0, &grp.sin_addr) }

        let msg = "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1982\r\nMAN: \"ssdp:discover\"\r\nST: wifi_bulb\r\n\r\n"
        let data = Array(msg.utf8)
        var found: [String: YeelightDiscovered] = [:]
        let start = Date()
        var sends = 0
        var lastSend = Date.distantPast
        var buf = [UInt8](repeating: 0, count: 2048)

        while Date().timeIntervalSince(start) < timeout {
            if sends < retries, Date().timeIntervalSince(lastSend) > 0.6 {
                _ = withUnsafePointer(to: &grp) { gp in
                    gp.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        data.withUnsafeBytes { bp in
                            sendto(fd, bp.baseAddress, data.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }
                sends += 1
                lastSend = Date()
            }
            let n = recv(fd, &buf, buf.count, 0)
            if n <= 0 { continue }
            let txt = String(decoding: buf[0..<n], as: UTF8.self)
            var f: [String: String] = [:]
            for raw in txt.split(whereSeparator: { $0.isNewline }) {
                guard let idx = raw.firstIndex(of: ":") else { continue }
                let key = raw[..<idx].trimmingCharacters(in: .whitespaces).lowercased()
                let val = raw[raw.index(after: idx)...].trimmingCharacters(in: .whitespaces)
                if !key.isEmpty { f[key] = val }
            }
            guard let loc = f["location"], let r = loc.range(of: "yeelight://") else { continue }
            let hostPort = loc[r.upperBound...].split(separator: ":")
            let ip = String(hostPort.first ?? "")
            guard !ip.isEmpty else { continue }
            let port = hostPort.count > 1 ? (UInt16(hostPort[1]) ?? 55443) : 55443
            let id = f["id"] ?? ip
            found[id] = YeelightDiscovered(
                ip: ip,
                port: port,
                id: id,
                model: f["model"] ?? "",
                name: f["name"] ?? ""
            )
        }
        return Array(found.values)
    }
}
