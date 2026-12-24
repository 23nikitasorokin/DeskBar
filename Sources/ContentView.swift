import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: MonitorViewModel
    @ObservedObject var mediaKeys = MediaKeyController.shared
    @ObservedObject var yeelight = YeelightController.shared
    var onDetachWindow: (() -> Void)?
    var onQuit: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            // MARK: - Display Section
            VStack(spacing: 8) {
                SectionHeader(
                    icon: "display",
                    title: viewModel.selectedDisplay?.name ?? (viewModel.isConnected ? "LG Monitor" : "Display"),
                    statusText: viewModel.isLoading ? "Scanning…" : (viewModel.isConnected ? "Connected" : "Disconnected"),
                    statusColor: viewModel.isConnected ? .green : (viewModel.isLoading ? .orange : .secondary.opacity(0.5)),
                    isLoading: viewModel.isLoading,
                    displayMenu: viewModel.displays.count > 1 ? viewModel.displays : nil,
                    selectedDisplayUUID: viewModel.selectedDisplay?.uuid,
                    onSelectDisplay: { viewModel.selectDisplay($0) },
                    onRefresh: { viewModel.refreshDisplays() }
                )

                if !viewModel.isConnected {
                    noDisplayView
                } else {
                    // Brightness Card (matches Front/Back Light style)
                    VStack(spacing: 9) {
                        HStack(spacing: 6) {
                            Image(systemName: "sun.max.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.primary)
                            Text("Brightness")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(.primary)

                            Spacer()

                            valueBadge("\(Int(viewModel.brightness.rounded()))%")
                        }

                        HStack(spacing: 8) {
                            Image(systemName: "sun.min.fill")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                                .frame(width: 18)
                            CleanSlider(
                                value: Binding(
                                    get: { viewModel.brightness },
                                    set: { viewModel.setBrightnessValue($0) }
                                ),
                                range: 0...100,
                                fillColor: .white
                            )
                            Image(systemName: "sun.max.fill")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .frame(width: 18)
                        }
                    }
                    .padding(12)
                    .background(cardBackground)
                    .cornerRadius(12)
                    .overlay(cardBorder)

                    // Volume Card (matches Front/Back Light style)
                    VStack(spacing: 9) {
                        HStack(spacing: 6) {
                            Image(systemName: volumeIcon)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.primary)
                            Text("Volume")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(.primary)

                            Spacer()

                            pillToggle(
                                label: viewModel.isMuted ? "Muted" : "Mute",
                                isActive: viewModel.isMuted,
                                action: { viewModel.toggleMute() }
                            )

                            valueBadge("\(Int(viewModel.volume.rounded()))%")
                        }

                        HStack(spacing: 8) {
                            Image(systemName: "speaker.fill")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                                .frame(width: 18)
                            CleanSlider(
                                value: Binding(
                                    get: { viewModel.volume },
                                    set: { viewModel.setVolumeValue($0) }
                                ),
                                range: 0...100,
                                fillColor: .white,
                                isDisabled: viewModel.isMuted
                            )
                            Image(systemName: "speaker.wave.3.fill")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                                .frame(width: 18)
                        }
                    }
                    .padding(12)
                    .background(cardBackground)
                    .cornerRadius(12)
                    .overlay(cardBorder)
                }
            }

            Divider()
                .opacity(0.35)

            // MARK: - Light Bar Section
            YeelightSectionView(yeelight: yeelight)

            Divider()
                .opacity(0.35)

            // MARK: - Footer
            footerView
        }
        .padding(.top, 14)
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .frame(width: 332)
    }

    private var volumeIcon: String {
        if viewModel.isMuted || viewModel.volume == 0 {
            return "speaker.slash.fill"
        } else if viewModel.volume < 33 {
            return "speaker.wave.1.fill"
        } else if viewModel.volume < 66 {
            return "speaker.wave.2.fill"
        } else {
            return "speaker.wave.3.fill"
        }
    }

    private var noDisplayView: some View {
        HStack(spacing: 10) {
            Image(systemName: "display.trianglebadge.exclamationmark")
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text("No External Monitor")
                    .font(.system(size: 12, weight: .semibold))
                Text("Mac keyboard controls work natively.")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .background(cardBackground)
        .cornerRadius(12)
        .overlay(cardBorder)
    }

    private var footerView: some View {
        HStack {
            if let onDetachWindow = onDetachWindow {
                Button(action: onDetachWindow) {
                    HStack(spacing: 4) {
                        Image(systemName: "macwindow.badge.plus")
                            .font(.system(size: 10.5))
                        Text("Detach")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }

            Spacer()

            if !viewModel.isConnected {
                HStack(spacing: 4) {
                    Image(systemName: "keyboard")
                        .font(.system(size: 10))
                    Text("Native macOS Keys")
                        .font(.system(size: 10))
                }
                .foregroundColor(.secondary)
            } else if mediaKeys.isTrusted {
                HStack(spacing: 5) {
                    Image(systemName: "keyboard")
                        .font(.system(size: 10))
                    Text("F1/F2 Active")
                        .font(.system(size: 10))
                    Circle()
                        .fill(Color.green.opacity(0.85))
                        .frame(width: 5, height: 5)
                }
                .foregroundColor(.secondary)
            } else {
                Button(action: { MediaKeyController.openAccessibilitySettings() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                        Text("Enable Keys")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundColor(.orange)
                }
                .buttonStyle(.plain)
            }

            Spacer()

            if let onQuit = onQuit {
                Button(action: onQuit) {
                    Text("Quit")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Unified Section Header (identical for Display & Light Bar)
struct SectionHeader: View {
    let icon: String
    let title: String
    let statusText: String
    let statusColor: Color
    let isLoading: Bool
    var onStatusTap: (() -> Void)? = nil
    var displayMenu: [DDCDisplay]? = nil
    var selectedDisplayUUID: String? = nil
    var onSelectDisplay: ((DDCDisplay) -> Void)? = nil
    let onRefresh: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 28, height: 28)
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.primary)
            }

            VStack(alignment: .leading, spacing: 1) {
                if let displays = displayMenu, displays.count > 1, let onSelect = onSelectDisplay {
                    Menu {
                        ForEach(displays, id: \.uuid) { display in
                            Button(action: { onSelect(display) }) {
                                HStack {
                                    Text(display.name)
                                    if display.uuid == selectedDisplayUUID {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.primary)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(.secondary)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                } else {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.primary)
                }

                if let onStatusTap = onStatusTap {
                    Button(action: onStatusTap) {
                        statusRow
                    }
                    .buttonStyle(.plain)
                    .help("Click to edit IP")
                } else {
                    statusRow
                }
            }

            Spacer()

            Button(action: onRefresh) {
                ZStack {
                    Circle()
                        .fill(Color.primary.opacity(0.07))
                        .frame(width: 26, height: 26)
                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.58)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.primary.opacity(0.85))
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(isLoading)
        }
        .padding(.bottom, 2)
    }

    private var statusRow: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(statusColor)
                .frame(width: 6, height: 6)
            Text(statusText)
                .font(.system(size: 10.5, weight: .regular).monospacedDigit())
                .foregroundColor(.secondary)
        }
    }
}

// MARK: - Yeelight Light Bar Section
struct YeelightSectionView: View {
    @ObservedObject var yeelight: YeelightController

    var body: some View {
        VStack(spacing: 8) {
            SectionHeader(
                icon: "light.strip.2.fill",
                title: "Light Bar",
                statusText: yeelight.isScanning ? "Scanning…" : yeelight.statusText,
                statusColor: yeelight.isConnected ? .green : .orange,
                isLoading: yeelight.isScanning,
                onStatusTap: {
                    yeelight.ipDraft = yeelight.lampIP
                    yeelight.editingIP.toggle()
                },
                onRefresh: { yeelight.refresh() }
            )

            if yeelight.editingIP {
                HStack(spacing: 6) {
                    TextField("Lamp IP (e.g. 192.168.31.117)", text: $yeelight.ipDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11).monospacedDigit())
                    Button("Connect") {
                        yeelight.setManualIP(yeelight.ipDraft)
                        yeelight.editingIP = false
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }

            // Front Light Card
            VStack(spacing: 9) {
                HStack(spacing: 6) {
                    Image(systemName: yeelight.frontOn ? "lightbulb.fill" : "lightbulb")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(yeelight.frontOn ? temperaturePreviewColor(yeelight.frontColorTemp) : .secondary)
                    Text("Front Light")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.primary)

                    Spacer()

                    pillToggle(label: yeelight.frontOn ? "On" : "Off", isActive: yeelight.frontOn) {
                        yeelight.setFrontPower(!yeelight.frontOn)
                    }

                    valueBadge("\(Int(yeelight.frontBrightness.rounded()))%")
                }

                HStack(spacing: 8) {
                    Image(systemName: "sun.min.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .frame(width: 18)
                    CleanSlider(
                        value: Binding(
                            get: { yeelight.frontBrightness },
                            set: { yeelight.setFrontBrightness($0) }
                        ),
                        range: 1...100,
                        fillColor: temperaturePreviewColor(yeelight.frontColorTemp),
                        isDisabled: !yeelight.frontOn
                    )
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .frame(width: 18)
                }

                HStack(spacing: 8) {
                    Image(systemName: "thermometer.medium")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .frame(width: 18)
                    CleanSlider(
                        value: Binding(
                            get: { yeelight.frontColorTemp },
                            set: { yeelight.setFrontColorTemp($0) }
                        ),
                        range: 2700...6500,
                        trackGradient: LinearGradient(
                            colors: [
                                Color(red: 1.0, green: 0.66, blue: 0.28),
                                Color(red: 1.0, green: 0.94, blue: 0.84),
                                Color(red: 0.72, green: 0.88, blue: 1.0),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        isDisabled: !yeelight.frontOn
                    )
                    Text("\(Int(yeelight.frontColorTemp.rounded()))K")
                        .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                        .foregroundColor(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }
            .padding(12)
            .background(cardBackground)
            .cornerRadius(12)
            .overlay(cardBorder)

            // Back Light Card
            VStack(spacing: 9) {
                HStack(spacing: 6) {
                    Image(systemName: yeelight.backOn ? "sparkles" : "sparkle")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(yeelight.backOn ? yeelight.backColor : .secondary)
                    Text("Back Light")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.primary)

                    Spacer()

                    pillToggle(label: yeelight.backOn ? "On" : "Off", isActive: yeelight.backOn) {
                        yeelight.setBackPower(!yeelight.backOn)
                    }

                    valueBadge("\(Int(yeelight.backBrightness.rounded()))%")
                }

                HStack(spacing: 8) {
                    Image(systemName: "sun.min.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .frame(width: 18)
                    CleanSlider(
                        value: Binding(
                            get: { yeelight.backBrightness },
                            set: { yeelight.setBackBrightness($0) }
                        ),
                        range: 1...100,
                        fillColor: yeelight.backColor,
                        isDisabled: !yeelight.backOn
                    )
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .frame(width: 18)
                }

                HStack(spacing: 8) {
                    Image(systemName: "paintpalette.fill")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .frame(width: 18)
                    CleanSlider(
                        value: Binding(
                            get: { yeelight.backHue },
                            set: { yeelight.setBackHue($0) }
                        ),
                        range: 0...1,
                        trackGradient: LinearGradient(
                            colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink, .red],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        isDisabled: !yeelight.backOn
                    )
                    Circle()
                        .fill(yeelight.backOn ? yeelight.backColor : Color.secondary.opacity(0.35))
                        .frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.7))
                        .frame(width: 34, alignment: .trailing)
                }
            }
            .padding(12)
            .background(cardBackground)
            .cornerRadius(12)
            .overlay(cardBorder)
        }
    }

    private func temperaturePreviewColor(_ kelvin: Double) -> Color {
        let t = max(0, min(1, (kelvin - 2700) / (6500 - 2700)))
        return Color(
            red: 1.0 - t * 0.20,
            green: 0.72 + t * 0.20,
            blue: 0.36 + t * 0.64
        )
    }
}

// MARK: - Shared Styling & Controls
private var cardBackground: some View {
    Color(nsColor: .controlBackgroundColor).opacity(0.58)
}

private var cardBorder: some View {
    RoundedRectangle(cornerRadius: 12)
        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
}

struct CleanSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var fillColor: Color = .primary
    var trackGradient: LinearGradient? = nil
    var isDisabled: Bool = false

    private let trackHeight: CGFloat = 6
    private let thumbSize: CGFloat = 16

    var body: some View {
        GeometryReader { geo in
            let usable = max(1, geo.size.width - thumbSize)
            let progress = max(0, min(1, (value - range.lowerBound) / max(0.0001, range.upperBound - range.lowerBound)))
            let thumbX = progress * usable

            ZStack(alignment: .leading) {
                if let gradient = trackGradient {
                    Capsule()
                        .fill(gradient)
                        .frame(height: trackHeight)
                        .opacity(isDisabled ? 0.30 : 0.92)
                } else {
                    Capsule()
                        .fill(Color.primary.opacity(0.14))
                        .frame(height: trackHeight)

                    Capsule()
                        .fill(fillColor)
                        .frame(width: max(trackHeight, thumbX + thumbSize * 0.5), height: trackHeight)
                        .opacity(isDisabled ? 0.30 : 0.95)
                }

                Circle()
                    .fill(Color.white)
                    .frame(width: thumbSize, height: thumbSize)
                    .shadow(color: Color.black.opacity(0.32), radius: 2.5, x: 0, y: 1)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
                    .offset(x: thumbX)
                    .opacity(isDisabled ? 0.45 : 1.0)
            }
            .frame(height: thumbSize + 4)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard !isDisabled else { return }
                        let pct = max(0, min(1, (drag.location.x - thumbSize * 0.5) / usable))
                        value = range.lowerBound + pct * (range.upperBound - range.lowerBound)
                    }
            )
        }
        .frame(height: thumbSize + 4)
    }
}

private func pillToggle(label: String, isActive: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Text(label)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 9)
            .padding(.vertical, 2.5)
            .background(isActive ? Color.primary : Color.primary.opacity(0.08))
            .foregroundColor(isActive ? Color(nsColor: .windowBackgroundColor) : .secondary)
            .cornerRadius(5)
    }
    .buttonStyle(.plain)
}

private func valueBadge(_ text: String) -> some View {
    Text(text)
        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
        .foregroundColor(.primary)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(Color.primary.opacity(0.08))
        .cornerRadius(5)
        .frame(minWidth: 42, alignment: .center)
}
