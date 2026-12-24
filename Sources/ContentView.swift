import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: MonitorViewModel
    @ObservedObject var mediaKeys = MediaKeyController.shared
    @ObservedObject var yeelight = YeelightController.shared
    var onDetachWindow: (() -> Void)?
    var onQuit: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            headerView

            if !viewModel.isConnected {
                noDisplayView
            } else {
                // Brightness
                CleanControlCard(
                    title: "Brightness",
                    iconName: "sun.max.fill",
                    value: Binding(
                        get: { viewModel.brightness },
                        set: { viewModel.setBrightnessValue($0) }
                    ),
                    presets: [25, 50, 75, 100],
                    accentColor: .white,
                    onDecrement: { viewModel.adjustBrightness(by: -5) },
                    onIncrement: { viewModel.adjustBrightness(by: 5) }
                )

                // Volume
                CleanVolumeCard(viewModel: viewModel)
            }

            // Subtle section divider
            YeelightSectionView(yeelight: yeelight)

            Divider()
                .opacity(0.35)

            footerView
        }
        .padding(.top, 14)
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .frame(width: 332)
    }

    // MARK: - Header
    private var headerView: some View {
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 30, height: 30)
                Image(systemName: "display")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(.primary)
            }

            VStack(alignment: .leading, spacing: 1) {
                if viewModel.displays.count > 1 {
                    Menu {
                        ForEach(viewModel.displays, id: \.uuid) { display in
                            Button(action: { viewModel.selectDisplay(display) }) {
                                HStack {
                                    Text(display.name)
                                    if display.uuid == viewModel.selectedDisplay?.uuid {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(viewModel.selectedDisplay?.name ?? "Select Monitor")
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
                    Text(viewModel.selectedDisplay?.name ?? (viewModel.isConnected ? "LG Monitor" : "No External Monitor"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(viewModel.isConnected ? .primary : .secondary)
                }

                HStack(spacing: 5) {
                    Circle()
                        .fill(viewModel.isConnected ? Color.green : (viewModel.isLoading ? Color.orange : Color.secondary.opacity(0.4)))
                        .frame(width: 6, height: 6)
                    Text(viewModel.isLoading ? "Scanning…" : (viewModel.isConnected ? "Connected" : "Disconnected"))
                        .font(.system(size: 10.5, weight: .regular))
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            Button(action: {
                viewModel.refreshDisplays()
                yeelight.refresh()
            }) {
                ZStack {
                    Circle()
                        .fill(Color.primary.opacity(0.07))
                        .frame(width: 26, height: 26)
                    if viewModel.isLoading || yeelight.isScanning {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.6)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.primary.opacity(0.85))
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isLoading && yeelight.isScanning)
            .help("Refresh monitor and Yeelight lamp")
        }
        .padding(.bottom, 2)
    }

    // MARK: - No Display View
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

    // MARK: - Footer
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

// MARK: - Shared Card Styling
private var cardBackground: some View {
    Color(nsColor: .controlBackgroundColor).opacity(0.58)
}

private var cardBorder: some View {
    RoundedRectangle(cornerRadius: 12)
        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
}

// MARK: - Custom Control Center Slider (ZERO tick marks!)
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
                // Base track (or gradient track for CT / Hue)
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

                // Crisp white circular thumb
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

// MARK: - Monitor Brightness Card
struct CleanControlCard: View {
    let title: String
    let iconName: String
    @Binding var value: Double
    let presets: [Int]
    var accentColor: Color = .primary
    let onDecrement: () -> Void
    let onIncrement: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: iconName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.primary)
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.primary)
                }

                Spacer()

                valueBadge("\(Int(value.rounded()))%")
            }

            HStack(spacing: 8) {
                StepperButton(icon: "minus", action: onDecrement)
                CleanSlider(value: $value, range: 0...100, fillColor: accentColor)
                StepperButton(icon: "plus", action: onIncrement)
            }

            HStack(spacing: 6) {
                ForEach(presets, id: \.self) { p in
                    let isSelected = Int(value.rounded()) == p
                    Button(action: { value = Double(p) }) {
                        Text("\(p)%")
                            .font(.system(size: 10, weight: isSelected ? .semibold : .medium).monospacedDigit())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(isSelected ? Color.primary : Color.primary.opacity(0.06))
                            .foregroundColor(isSelected ? Color(nsColor: .windowBackgroundColor) : .secondary)
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .background(cardBackground)
        .cornerRadius(12)
        .overlay(cardBorder)
    }
}

// MARK: - Monitor Volume Card
struct CleanVolumeCard: View {
    @ObservedObject var viewModel: MonitorViewModel

    var volumeIcon: String {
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

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: volumeIcon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.primary)
                Text("Volume")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.primary)

                Spacer()

                Button(action: { viewModel.toggleMute() }) {
                    Text(viewModel.isMuted ? "Muted" : "Mute")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(viewModel.isMuted ? Color.primary : Color.primary.opacity(0.08))
                        .foregroundColor(viewModel.isMuted ? Color(nsColor: .windowBackgroundColor) : .primary)
                        .cornerRadius(5)
                }
                .buttonStyle(.plain)

                valueBadge("\(Int(viewModel.volume.rounded()))%")
            }

            HStack(spacing: 8) {
                StepperButton(icon: "minus", action: { viewModel.adjustVolume(by: -5) })
                CleanSlider(
                    value: Binding(
                        get: { viewModel.volume },
                        set: { viewModel.setVolumeValue($0) }
                    ),
                    range: 0...100,
                    fillColor: .white,
                    isDisabled: viewModel.isMuted
                )
                StepperButton(icon: "plus", action: { viewModel.adjustVolume(by: 5) })
            }

            HStack(spacing: 6) {
                ForEach([0, 25, 50, 75], id: \.self) { p in
                    let isSelected = Int(viewModel.volume.rounded()) == p
                    Button(action: { viewModel.setVolumeValue(Double(p)) }) {
                        Text("\(p)%")
                            .font(.system(size: 10, weight: isSelected ? .semibold : .medium).monospacedDigit())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(isSelected ? Color.primary : Color.primary.opacity(0.06))
                            .foregroundColor(isSelected ? Color(nsColor: .windowBackgroundColor) : .secondary)
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .background(cardBackground)
        .cornerRadius(12)
        .overlay(cardBorder)
    }
}

// MARK: - Yeelight Light Bar Section (2 Clean Sliders per Lamp, No Presets)
struct YeelightSectionView: View {
    @ObservedObject var yeelight: YeelightController

    var body: some View {
        VStack(spacing: 10) {
            // Section header
            HStack {
                Text("LIGHT BAR")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.secondary)

                Spacer()

                if yeelight.isScanning {
                    HStack(spacing: 4) {
                        ProgressView().controlSize(.mini).scaleEffect(0.55)
                        Text("Scanning…")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                } else {
                    Button(action: {
                        yeelight.ipDraft = yeelight.lampIP
                        yeelight.editingIP.toggle()
                    }) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(yeelight.isConnected ? Color.green : Color.orange)
                                .frame(width: 5, height: 5)
                            Text(yeelight.statusText)
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundColor(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Click to edit lamp IP")
                }
            }
            .padding(.top, 2)
            .padding(.horizontal, 2)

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
            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: yeelight.frontOn ? "lightbulb.fill" : "lightbulb")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(yeelight.frontOn ? temperaturePreviewColor(yeelight.frontColorTemp) : .secondary)
                    Text("Front Light")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.primary)

                    Spacer()

                    powerPill(isOn: yeelight.frontOn) {
                        yeelight.setFrontPower(!yeelight.frontOn)
                    }

                    valueBadge("\(Int(yeelight.frontBrightness.rounded()))%")
                }

                // Brightness slider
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

                // Color Temperature slider (warm amber -> neutral white -> cool blue)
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
            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: yeelight.backOn ? "sparkles" : "sparkle")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(yeelight.backOn ? yeelight.backColor : .secondary)
                    Text("Back Light")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.primary)

                    Spacer()

                    powerPill(isOn: yeelight.backOn) {
                        yeelight.setBackPower(!yeelight.backOn)
                    }

                    valueBadge("\(Int(yeelight.backBrightness.rounded()))%")
                }

                // Brightness slider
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

                // Hue rainbow slider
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

// MARK: - Helpers
private func powerPill(isOn: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Text(isOn ? "On" : "Off")
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 9)
            .padding(.vertical, 2.5)
            .background(isOn ? Color.primary : Color.primary.opacity(0.08))
            .foregroundColor(isOn ? Color(nsColor: .windowBackgroundColor) : .secondary)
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

struct StepperButton: View {
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 20, height: 20)
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.primary.opacity(0.85))
            }
        }
        .buttonStyle(.plain)
    }
}
