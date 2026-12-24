import Foundation
import ScreenCaptureKit
import CoreMedia
import CoreVideo
import CoreGraphics
import QuartzCore
import SwiftUI
import AppKit
import Darwin

enum SyncMode: String {
    case off
    case screen
    case music
}

/// Captures either the main/external display color (Screen Sync / Ambilight)
/// or system audio energy (Music Sync) using ScreenCaptureKit and streams RGB
/// updates directly to the Yeelight Screen Light Bar rear backlight (bg_set_rgb).
final class YeelightSyncEngine: NSObject, SCStreamOutput {
    var onColorUpdate: ((Color) -> Void)?
    var onStatusChange: ((String?) -> Void)?

    private var stream: SCStream?
    private let queue = DispatchQueue(label: "com.user.LGControl.YeelightSync", qos: .userInteractive)
    private var generation: Int = 0
    private var currentMode: SyncMode = .off

    // Target lamp
    private var lampIP: String = ""
    private var lampPort: UInt16 = 55443

    // Throttling & smoothing
    private var lastSendTime: CFTimeInterval = 0
    private var smoothR: Double = 0
    private var smoothG: Double = 0
    private var smoothB: Double = 0

    // Audio filter state
    private var lp1: Double = 0
    private var lp2: Double = 0
    private var bassPeak: Double = 0.05
    private var audioHue: Double = 0

    func start(mode: SyncMode, ip: String, port: UInt16 = 55443, displayID: CGDirectDisplayID? = nil) {
        queue.async {
            self.generation += 1
            let gen = self.generation
            self.teardown()
            guard mode != .off, !ip.isEmpty else { return }

            self.currentMode = mode
            self.lampIP = ip
            self.lampPort = port
            self.lastSendTime = 0
            self.lp1 = 0
            self.lp2 = 0
            self.bassPeak = 0.05

            // Enable rear power & stop any active color flow first
            Self.sendTCPOneShot(ip: ip, port: port, method: "bg_set_power", params: ["on", "smooth", 150])
            Self.sendTCPOneShot(ip: ip, port: port, method: "bg_stop_cf", params: [])

            SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, error in
                self.queue.async {
                    guard gen == self.generation else { return }
                    if let error = error {
                        self.teardown()
                        DispatchQueue.main.async {
                            self.onStatusChange?("Allow Screen Recording")
                        }
                        NSLog("[LGControl] ScreenCaptureKit error: \(error.localizedDescription)")
                        return
                    }
                    let targetDisplay = content?.displays.first(where: { $0.displayID == displayID })
                        ?? content?.displays.first(where: { $0.displayID == CGMainDisplayID() })
                        ?? content?.displays.first
                    guard let display = targetDisplay else {
                        self.teardown()
                        return
                    }

                    let cfg = SCStreamConfiguration()
                    if mode == .screen {
                        cfg.width = 64
                        cfg.height = 36
                        cfg.pixelFormat = kCVPixelFormatType_32BGRA
                        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 15)
                        cfg.queueDepth = 2
                        cfg.capturesAudio = false
                    } else {
                        cfg.width = 2
                        cfg.height = 2
                        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 1)
                        cfg.capturesAudio = true
                        cfg.excludesCurrentProcessAudio = true
                        cfg.sampleRate = 48000
                        cfg.channelCount = 2
                    }

                    let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
                    let scStream = SCStream(filter: filter, configuration: cfg, delegate: nil)
                    do {
                        try scStream.addStreamOutput(
                            self,
                            type: mode == .screen ? .screen : .audio,
                            sampleHandlerQueue: self.queue
                        )
                    } catch {
                        self.teardown()
                        DispatchQueue.main.async {
                            self.onStatusChange?("Sync failed")
                        }
                        return
                    }

                    scStream.startCapture { err in
                        self.queue.async {
                            guard gen == self.generation else {
                                scStream.stopCapture(completionHandler: { _ in })
                                return
                            }
                            if let err = err {
                                self.teardown()
                                DispatchQueue.main.async {
                                    self.onStatusChange?("Allow Screen Recording")
                                }
                                NSLog("[LGControl] startCapture failed: \(err.localizedDescription)")
                            } else {
                                self.stream = scStream
                                DispatchQueue.main.async {
                                    self.onStatusChange?(mode == .screen ? "Screen Sync" : "Music Sync")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    func stop() {
        queue.async {
            self.generation += 1
            self.teardown()
        }
    }

    private func teardown() {
        if let s = stream {
            s.stopCapture(completionHandler: { _ in })
            stream = nil
        }
        currentMode = .off
    }

    // MARK: - SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        let now = CACurrentMediaTime()
        if type == .screen && currentMode == .screen {
            guard now - lastSendTime >= 0.095 else { return } // ~10 Hz smooth TCP rate limit
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let (r, g, b) = sampleAverageColor(pixelBuffer)
            // Gentle smoothing + vivid saturation boost
            smoothR = smoothR * 0.45 + r * 0.55
            smoothG = smoothG * 0.45 + g * 0.55
            smoothB = smoothB * 0.45 + b * 0.55
            let (vr, vg, vb) = boostVibrance(smoothR, smoothG, smoothB)
            lastSendTime = now
            pushRGB(vr, vg, vb)
        } else if type == .audio && currentMode == .music {
            processAudio(sampleBuffer, now: now)
        }
    }

    private func sampleAverageColor(_ pixelBuffer: CVPixelBuffer) -> (Double, Double, Double) {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return (0.2, 0.2, 0.2) }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bpr = CVPixelBufferGetBytesPerRow(pixelBuffer)

        var rSum = 0.0, gSum = 0.0, bSum = 0.0
        var count = 0.0
        let ptr = base.assumingMemoryBound(to: UInt8.self)

        // Sample upper/edge band weighted for monitor backlight feel
        for y in 0..<height {
            let row = ptr + y * bpr
            for x in 0..<width {
                let b = Double(row[x * 4]) / 255.0
                let g = Double(row[x * 4 + 1]) / 255.0
                let r = Double(row[x * 4 + 2]) / 255.0
                let lum = 0.299 * r + 0.587 * g + 0.114 * b
                let w = lum > 0.06 ? (0.4 + lum) : 0.08
                rSum += r * w
                gSum += g * w
                bSum += b * w
                count += w
            }
        }
        guard count > 0 else { return (0.2, 0.2, 0.2) }
        return (rSum / count, gSum / count, bSum / count)
    }

    private func boostVibrance(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let ns = NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
        var h: CGFloat = 0, s: CGFloat = 0, br: CGFloat = 0, a: CGFloat = 0
        ns.getHue(&h, saturation: &s, brightness: &br, alpha: &a)
        let boostedS = min(1.0, s * 1.35)
        let boostedB = max(0.18, min(1.0, br * 1.15))
        let out = NSColor(hue: h, saturation: boostedS, brightness: boostedB, alpha: 1.0).usingColorSpace(.sRGB) ?? ns
        return (Double(out.redComponent), Double(out.greenComponent), Double(out.blueComponent))
    }

    private func processAudio(_ sampleBuffer: CMSampleBuffer, now: CFTimeInterval) {
        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var length = 0
        var dataPtr: UnsafeMutablePointer<Int8>?
        let status = CMBlockBufferGetDataPointer(blockBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &dataPtr)
        guard status == kCMBlockBufferNoErr, let ptr = dataPtr, length >= 4 else { return }

        let floatCount = length / MemoryLayout<Float>.size
        let samples = ptr.withMemoryRebound(to: Float.self, capacity: floatCount) {
            UnsafeBufferPointer(start: $0, count: floatCount)
        }

        var bassEnergy = 0.0
        var midEnergy = 0.0
        var highEnergy = 0.0
        let strideStep = max(1, floatCount / 160)
        var n = 0.0
        for i in stride(from: 0, to: floatCount, by: strideStep) {
            let x = Double(samples[i])
            lp1 += 0.028 * (x - lp1)
            lp2 += 0.22 * (x - lp2)
            let bass = lp1
            let mid = lp2 - lp1
            let high = x - lp2
            bassEnergy += bass * bass
            midEnergy += mid * mid
            highEnergy += high * high
            n += 1
        }
        guard n > 0 else { return }
        let bassRms = sqrt(bassEnergy / n)
        let midRms = sqrt(midEnergy / n)
        let highRms = sqrt(highEnergy / n)

        bassPeak = max(bassRms, bassPeak * 0.992, 0.02)
        let intensity = min(1.0, (bassRms / bassPeak) * 1.15)
        audioHue = (audioHue + 0.004 + midRms * 0.15 + highRms * 0.08).truncatingRemainder(dividingBy: 1.0)

        guard now - lastSendTime >= 0.095 else { return }
        lastSendTime = now

        let out = NSColor(hue: CGFloat(audioHue), saturation: 0.92, brightness: CGFloat(max(0.10, intensity)), alpha: 1.0).usingColorSpace(.sRGB) ?? .white
        pushRGB(Double(out.redComponent), Double(out.greenComponent), Double(out.blueComponent), bright: max(5, min(100, Int((intensity * 100).rounded()))))
    }

    private func pushRGB(_ r: Double, _ g: Double, _ b: Double, bright: Int? = nil) {
        let ri = max(0, min(255, Int((r * 255).rounded())))
        let gi = max(0, min(255, Int((g * 255).rounded())))
        let bi = max(0, min(255, Int((b * 255).rounded())))
        let rgb = max(1, (ri << 16) | (gi << 8) | bi)

        Self.sendTCPOneShot(ip: lampIP, port: lampPort, method: "bg_set_rgb", params: [rgb, "smooth", 90])
        if let br = bright {
            Self.sendTCPOneShot(ip: lampIP, port: lampPort, method: "bg_set_bright", params: [br, "smooth", 90])
        }
        let uiColor = Color(red: r, green: g, blue: b)
        DispatchQueue.main.async {
            self.onColorUpdate?(uiColor)
        }
    }

    private static func sendTCPOneShot(ip: String, port: UInt16, method: String, params: [Any]) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        defer { close(fd) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        _ = ip.withCString { inet_pton(AF_INET, $0, &addr.sin_addr) }

        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if rc != 0 && errno != EINPROGRESS { return }
        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        guard poll(&pfd, 1, 200) > 0 else { return }

        let obj: [String: Any] = ["id": 1, "method": method, "params": params]
        guard var payload = try? JSONSerialization.data(withJSONObject: obj) else { return }
        payload.append(contentsOf: [0x0D, 0x0A])
        _ = payload.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, payload.count, 0) }
    }
}
