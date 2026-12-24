import Foundation
import SwiftUI
import Darwin

struct YeelightDiscovered {
    let ip: String
    let port: UInt16
    let id: String
    let model: String
    let name: String
}

@MainActor
final class YeelightController: ObservableObject {
    static let shared = YeelightController()

    @Published var isConnected: Bool = false
    @Published var isScanning: Bool = false
    @Published var lampName: String = "Yeelight Light Bar"
    @Published var lampIP: String = ""

    // Front (main) lamp state
    @Published var frontOn: Bool = false
    @Published var frontBrightness: Double = 60
    @Published var frontColorTemp: Double = 4000 // 2700K..6500K

    // Back (ambient RGB) lamp state
    @Published var backOn: Bool = false
    @Published var backBrightness: Double = 60
    @Published var backColor: Color = Color(red: 1.0, green: 0.45, blue: 0.15)

    private let ioQueue = DispatchQueue(label: "com.user.LGControl.YeelightIO", qos: .userInitiated)
    private var lastPort: UInt16 = 55443
    private var msgId: Int = 1
    private var pendingWork: [String: DispatchWorkItem] = [:]

    private let savedIPKey = "yeelight.lastIP"
    private let savedPortKey = "yeelight.lastPort"

    private init() {
        let savedIP = UserDefaults.standard.string(forKey: savedIPKey) ?? ""
        let savedPort = UserDefaults.standard.integer(forKey: savedPortKey)
        if !savedIP.isEmpty {
            self.lampIP = savedIP
            self.lastPort = savedPort > 0 ? UInt16(savedPort) : 55443
            fetchState(ip: savedIP, port: self.lastPort)
        } else {
            discover()
        }
    }

    func discover() {
        guard !isScanning else { return }
        isScanning = true
        let fallbackIP = self.lampIP
        let fallbackPort = self.lastPort

        ioQueue.async { [weak self] in
            let devices = Self.ssdpDiscover(timeout: 2.2, retries: 2)
            // Prefer lamp/light bar models with bg support if multiple Yeelight bulbs exist
            let chosen = devices.first(where: { $0.model.lowercased().contains("lamp") || $0.model.lowercased().contains("ceil") })
                ?? devices.first

            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isScanning = false
                if let dev = chosen {
                    self.lampIP = dev.ip
                    self.lastPort = dev.port
                    self.lampName = dev.name.isEmpty ? "Yeelight (\(dev.model))" : dev.name
                    UserDefaults.standard.set(dev.ip, forKey: self.savedIPKey)
                    UserDefaults.standard.set(Int(dev.port), forKey: self.savedPortKey)
                    self.fetchState(ip: dev.ip, port: dev.port)
                } else if !fallbackIP.isEmpty {
                    self.fetchState(ip: fallbackIP, port: fallbackPort)
                } else {
                    self.isConnected = false
                }
            }
        }
    }

    func refresh() {
        if !lampIP.isEmpty {
            fetchState(ip: lampIP, port: lastPort)
        } else {
            discover()
        }
    }

    private func fetchState(ip: String, port: UInt16) {
        let reqId = nextId()
        ioQueue.async { [weak self] in
            let reply = Self.sendTCP(
                ip: ip,
                port: port,
                id: reqId,
                method: "get_prop",
                params: ["power", "bright", "ct", "bg_power", "bg_bright", "bg_rgb"],
                readTimeout: 0.9
            )
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard let reply = reply,
                      let data = reply.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let result = obj["result"] as? [Any],
                      result.count >= 6 else {
                    self.isConnected = false
                    return
                }
                self.isConnected = true
                self.lampIP = ip
                if let p = result[0] as? String { self.frontOn = (p == "on") }
                if let b = result[1] as? String, let v = Double(b) { self.frontBrightness = max(1, min(100, v)) }
                if let c = result[2] as? String, let v = Double(c) { self.frontColorTemp = max(2700, min(6500, v)) }
                if let bp = result[3] as? String { self.backOn = (bp == "on") }
                if let bb = result[4] as? String, let v = Double(bb) { self.backBrightness = max(1, min(100, v)) }
                if let rgbStr = result[5] as? String, let rgb = Int(rgbStr) {
                    let r = Double((rgb >> 16) & 0xFF) / 255.0
                    let g = Double((rgb >> 8) & 0xFF) / 255.0
                    let b = Double(rgb & 0xFF) / 255.0
                    self.backColor = Color(red: r, green: g, blue: b)
                }
            }
        }
    }

    // MARK: - Front Lamp Controls

    func setFrontPower(_ on: Bool) {
        frontOn = on
        send(method: "set_power", params: [on ? "on" : "off", "smooth", 180])
    }

    func setFrontBrightness(_ value: Double) {
        let clamped = max(1, min(100, value))
        frontBrightness = clamped
        if !frontOn { frontOn = true }
        sendThrottled(key: "frontBright", method: "set_bright", params: [Int(clamped.rounded()), "smooth", 120])
    }

    func setFrontColorTemp(_ kelvin: Double) {
        let clamped = max(2700, min(6500, kelvin))
        frontColorTemp = clamped
        if !frontOn { frontOn = true }
        sendThrottled(key: "frontCT", method: "set_ct_abx", params: [Int(clamped.rounded()), "smooth", 120])
    }

    // MARK: - Back Lamp (Ambient RGB) Controls

    func setBackPower(_ on: Bool) {
        backOn = on
        send(method: "bg_set_power", params: [on ? "on" : "off", "smooth", 180])
    }

    func setBackBrightness(_ value: Double) {
        let clamped = max(1, min(100, value))
        backBrightness = clamped
        if !backOn { backOn = true }
        sendThrottled(key: "backBright", method: "bg_set_bright", params: [Int(clamped.rounded()), "smooth", 120])
    }

    func setBackColor(_ color: Color) {
        backColor = color
        if !backOn {
            setBackPower(true)
        }
        let rgb = Self.rgbInt(from: color)
        sendThrottled(key: "backRGB", method: "bg_set_rgb", params: [rgb, "smooth", 120])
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
        ioQueue.async {
            _ = Self.sendTCP(ip: ip, port: port, id: id, method: method, params: params, readTimeout: 0.4)
        }
    }

    private func sendThrottled(key: String, method: String, params: [Any]) {
        pendingWork[key]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.send(method: method, params: params)
        }
        pendingWork[key] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.055, execute: work)
    }

    private static func rgbInt(from color: Color) -> Int {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .white
        let r = max(0, min(255, Int((ns.redComponent * 255).rounded())))
        let g = max(0, min(255, Int((ns.greenComponent * 255).rounded())))
        let b = max(0, min(255, Int((ns.blueComponent * 255).rounded())))
        return (r << 16) | (g << 8) | b
    }

    nonisolated private static func sendTCP(
        ip: String,
        port: UInt16,
        id: Int,
        method: String,
        params: [Any],
        readTimeout: Double
    ) -> String? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        _ = ip.withCString { inet_pton(AF_INET, $0, &addr.sin_addr) }

        var tv = timeval(
            tv_sec: Int(readTimeout),
            tv_usec: __darwin_suseconds_t((readTimeout - floor(readTimeout)) * 1_000_000)
        )
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard rc == 0 else { return nil }

        let obj: [String: Any] = ["id": id, "method": method, "params": params]
        guard var payload = try? JSONSerialization.data(withJSONObject: obj) else { return nil }
        payload.append(contentsOf: [0x0D, 0x0A])
        _ = payload.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, payload.count, 0) }

        var acc = [UInt8]()
        var buf = [UInt8](repeating: 0, count: 2048)
        while true {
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
            if n <= 0 { break }
            acc.append(contentsOf: buf[0..<n])
            if acc.count > 32768 { break }
        }
        return nil
    }

    nonisolated private static func ssdpDiscover(timeout: Double = 2.2, retries: Int = 2) -> [YeelightDiscovered] {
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
