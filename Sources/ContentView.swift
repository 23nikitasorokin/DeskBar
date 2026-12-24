import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: MonitorViewModel
    @ObservedObject var mediaKeys = MediaKeyController.shared
    @ObservedObject var yeelight = YeelightController.shared
    var onDetachWindow: (() -> Void)?
    var onQuit: (() -> Void)?
    
    var body: some View {
        VStack(spacing: 12) {
            // Header: Display Selector, Status & Refresh
            headerView
            
            Divider()
                .opacity(0.6)
            
            if !viewModel.isConnected {
                noDisplayView
            } else {
                // Brightness Control Card
                AppleControlCard(
                    title: "Brightness",
                    iconName: "sun.max.fill",
                    value: Binding(
                        get: { viewModel.brightness },
                        set: { viewModel.setBrightnessValue($0) }
                    ),
                    presets: [25, 50, 75, 100],
                    onDecrement: { viewModel.adjustBrightness(by: -5) },
                    onIncrement: { viewModel.adjustBrightness(by: 5) }
                )
                
                // Volume Control Card
                AppleVolumeCard(viewModel: viewModel)
            }
            
            Divider()
                .opacity(0.6)
            
            // Yeelight Screen Light Bar Section (Front + Back)
            YeelightSectionView(yeelight: yeelight)
            
            Divider()
                .opacity(0.6)
            
            // Footer: Actions
            footerView
        }
        .padding(.top, 14)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .frame(width: 340)
    }
    
    // MARK: - Header
    private var headerView: some View {
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color.primary.opacity(0.06))
                    .frame(width: 30, height: 30)
                Image(systemName: "display")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.primary)
            }
            
            VStack(alignment: .leading, spacing: 2) {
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
                    Text(viewModel.isLoading ? "Scanning..." : (viewModel.isConnected ? "Connected" : "No external monitor found"))
                        .font(.system(size: 11, weight: .regular))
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
                        .fill(Color.primary.opacity(0.06))
                        .frame(width: 26, height: 26)
                        .overlay(Circle().strokeBorder(Color(nsColor: .separatorColor).opacity(0.4), lineWidth: 0.5))
                    
                    if viewModel.isLoading || yeelight.isScanning {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.65)
                            .frame(width: 14, height: 14)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.primary)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isLoading && yeelight.isScanning)
            .help("Refresh monitor and Yeelight lamp")
        }
    }
    
    // MARK: - No Display View
    private var noDisplayView: some View {
        VStack(spacing: 8) {
            Image(systemName: "display.trianglebadge.exclamationmark")
                .font(.system(size: 22, weight: .medium))
                .foregroundColor(.secondary)
            Text("No External Monitor")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.primary)
            Text("Mac keyboard controls work natively.")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 8)
    }
    
    // MARK: - Footer
    private var footerView: some View {
        HStack(spacing: 12) {
            if let onDetachWindow = onDetachWindow {
                Button(action: onDetachWindow) {
                    HStack(spacing: 4) {
                        Image(systemName: "macwindow.badge.plus")
                            .font(.system(size: 11))
                        Text("Detach")
                            .font(.system(size: 11, weight: .regular))
                    }
                    .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help("Open as floating window")
            }
            
            Spacer()
            
            if !viewModel.isConnected {
                HStack(spacing: 5) {
                    Image(systemName: "keyboard")
                        .font(.system(size: 10))
                    Text("Keys: Native macOS")
                        .font(.system(size: 10, weight: .regular))
                }
                .foregroundColor(.secondary)
            } else if mediaKeys.isTrusted {
                HStack(spacing: 5) {
                    Image(systemName: "keyboard")
                        .font(.system(size: 10))
                    Text("F1/F2: Mouse Screen")
                        .font(.system(size: 10, weight: .regular))
                    Circle()
                        .fill(Color.green.opacity(0.8))
                        .frame(width: 5, height: 5)
                }
                .foregroundColor(.secondary)
            } else {
                Button(action: {
                    MediaKeyController.openAccessibilitySettings()
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                        Text("Enable F1/F2 Keys")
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
                        .font(.system(size: 11, weight: .regular))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help("Quit LG Control")
            }
        }
    }
}

// MARK: - Yeelight Light Bar (Front + Back)
struct YeelightSectionView: View {
    @ObservedObject var yeelight: YeelightController

    var body: some View {
        VStack(spacing: 12) {
            // Clean section header matching the monitor header style
            HStack {
                Text("LIGHT BAR")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.secondary)

                Spacer()

                if yeelight.isScanning {
                    HStack(spacing: 4) {
                        ProgressView().controlSize(.mini).scaleEffect(0.6)
                        Text("Scanning...")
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
                    .help("Click to change lamp IP")
                }
            }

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

            // Front Light Card: Brightness + Color Temperature sliders (no presets)
            VStack(spacing: 10) {
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: yeelight.frontOn ? "lightbulb.fill" : "lightbulb")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(yeelight.frontOn ? .primary : .secondary)
                        Text("Front Light")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.primary)
                    }

                    Spacer()

                    powerPill(isOn: yeelight.frontOn) {
                        yeelight.setFrontPower(!yeelight.frontOn)
                    }

                    valueBadge("\(Int(yeelight.frontBrightness.rounded()))%")
                }

                // Brightness slider
                HStack(spacing: 8) {
                    StepperButton(icon: "minus", action: { yeelight.adjustFrontBrightness(by: -5) })
                    Slider(
                        value: Binding(
                            get: { yeelight.frontBrightness },
                            set: { yeelight.setFrontBrightness($0) }
                        ),
                        in: 1...100,
                        step: 1
                    )
                    .tint(.primary)
                    .disabled(!yeelight.frontOn)
                    .opacity(yeelight.frontOn ? 1.0 : 0.4)
                    StepperButton(icon: "plus", action: { yeelight.adjustFrontBrightness(by: 5) })
                }

                // Color Temperature slider with warm->cool indicator
                HStack(spacing: 8) {
                    Text("\(Int(yeelight.frontColorTemp.rounded()))K")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundColor(.secondary)
                        .frame(width: 40, alignment: .leading)
                    Slider(
                        value: Binding(
                            get: { yeelight.frontColorTemp },
                            set: { yeelight.setFrontColorTemp($0) }
                        ),
                        in: 2700...6500,
                        step: 50
                    )
                    .tint(.orange)
                    .disabled(!yeelight.frontOn)
                    .opacity(yeelight.frontOn ? 1.0 : 0.4)
                    Circle()
                        .fill(temperaturePreviewColor(yeelight.frontColorTemp))
                        .frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.6))
                }
            }
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
            .cornerRadius(10)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor).opacity(0.4), lineWidth: 0.5))

            // Back Light Card: Brightness + Hue sliders (no presets)
            VStack(spacing: 10) {
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: yeelight.backOn ? "sparkles" : "sparkle")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(yeelight.backOn ? yeelight.backColor : .secondary)
                        Text("Back Light")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.primary)
                    }

                    Spacer()

                    powerPill(isOn: yeelight.backOn) {
                        yeelight.setBackPower(!yeelight.backOn)
                    }

                    valueBadge("\(Int(yeelight.backBrightness.rounded()))%")
                }

                // Brightness slider
                HStack(spacing: 8) {
                    StepperButton(icon: "minus", action: { yeelight.adjustBackBrightness(by: -5) })
                    Slider(
                        value: Binding(
                            get: { yeelight.backBrightness },
                            set: { yeelight.setBackBrightness($0) }
                        ),
                        in: 1...100,
                        step: 1
                    )
                    .tint(yeelight.backColor)
                    .disabled(!yeelight.backOn)
                    .opacity(yeelight.backOn ? 1.0 : 0.4)
                    StepperButton(icon: "plus", action: { yeelight.adjustBackBrightness(by: 5) })
                }

                // Hue rainbow slider
                HStack(spacing: 8) {
                    Text("Hue")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)
                        .frame(width: 40, alignment: .leading)
                    ZStack {
                        LinearGradient(
                            colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(height: 5)
                        .cornerRadius(2.5)
                        .opacity(yeelight.backOn ? 0.85 : 0.35)

                        Slider(
                            value: Binding(
                                get: { yeelight.backHue },
                                set: { yeelight.setBackHue($0) }
                            ),
                            in: 0...1
                        )
                        .tint(.clear)
                        .disabled(!yeelight.backOn)
                    }
                    Circle()
                        .fill(yeelight.backColor)
                        .frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.6))
                }
            }
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
            .cornerRadius(10)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor).opacity(0.4), lineWidth: 0.5))
        }
    }

    private func temperaturePreviewColor(_ kelvin: Double) -> Color {
        let t = max(0, min(1, (kelvin - 2700) / (6500 - 2700)))
        return Color(
            red: 1.0 - t * 0.16,
            green: 0.72 + t * 0.24,
            blue: 0.38 + t * 0.62
        )
    }

    private func powerPill(isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(isOn ? "On" : "Off")
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(isOn ? Color.primary : Color.primary.opacity(0.06))
                .foregroundColor(isOn ? Color(nsColor: .windowBackgroundColor) : Color.secondary)
                .cornerRadius(5)
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(isOn ? Color.clear : Color(nsColor: .separatorColor).opacity(0.4), lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
    }

    private func valueBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .foregroundColor(.primary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.06))
            .cornerRadius(5)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(nsColor: .separatorColor).opacity(0.4), lineWidth: 0.5))
    }
}

// MARK: - Apple Control Card
struct AppleControlCard: View {
    let title: String
    let iconName: String
    @Binding var value: Double
    let presets: [Int]
    let onDecrement: () -> Void
    let onIncrement: () -> Void
    
    var body: some View {
        VStack(spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: iconName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.primary)
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.primary)
                }
                
                Spacer()
                
                Text("\(Int(value.rounded()))%")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundColor(.primary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06))
                    .cornerRadius(5)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(nsColor: .separatorColor).opacity(0.4), lineWidth: 0.5))
            }
            
            HStack(spacing: 8) {
                StepperButton(icon: "minus", action: onDecrement)
                Slider(value: $value, in: 0...100, step: 1)
                    .tint(.primary)
                StepperButton(icon: "plus", action: onIncrement)
            }
            
            HStack(spacing: 6) {
                ForEach(presets, id: \.self) { p in
                    let isSelected = Int(value.rounded()) == p
                    Button(action: { value = Double(p) }) {
                        Text("\(p)%")
                            .font(.system(size: 10, weight: isSelected ? .semibold : .medium).monospacedDigit())
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(isSelected ? Color.primary : Color.primary.opacity(0.05))
                            .foregroundColor(isSelected ? Color(nsColor: .windowBackgroundColor) : Color.secondary)
                            .cornerRadius(5)
                            .overlay(
                                RoundedRectangle(cornerRadius: 5)
                                    .strokeBorder(isSelected ? Color.clear : Color(nsColor: .separatorColor).opacity(0.3), lineWidth: 0.5)
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
        .cornerRadius(10)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor).opacity(0.4), lineWidth: 0.5))
    }
}

// MARK: - Apple Volume Card
struct AppleVolumeCard: View {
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
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: volumeIcon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.primary)
                    Text("Volume")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.primary)
                }
                
                Spacer()
                
                Button(action: { viewModel.toggleMute() }) {
                    HStack(spacing: 4) {
                        Image(systemName: viewModel.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 9, weight: .semibold))
                        Text(viewModel.isMuted ? "Muted" : "Mute")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(viewModel.isMuted ? Color.primary : Color.primary.opacity(0.06))
                    .foregroundColor(viewModel.isMuted ? Color(nsColor: .windowBackgroundColor) : Color.primary)
                    .cornerRadius(5)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(viewModel.isMuted ? Color.clear : Color(nsColor: .separatorColor).opacity(0.4), lineWidth: 0.5)
                    )
                }
                .buttonStyle(.plain)
                
                Text("\(Int(viewModel.volume.rounded()))%")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundColor(.primary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06))
                    .cornerRadius(5)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(nsColor: .separatorColor).opacity(0.4), lineWidth: 0.5))
            }
            
            HStack(spacing: 8) {
                StepperButton(icon: "minus", action: { viewModel.adjustVolume(by: -5) })
                Slider(
                    value: Binding(
                        get: { viewModel.volume },
                        set: { viewModel.setVolumeValue($0) }
                    ),
                    in: 0...100,
                    step: 1
                )
                .tint(.primary)
                .disabled(viewModel.isMuted)
                .opacity(viewModel.isMuted ? 0.35 : 1.0)
                StepperButton(icon: "plus", action: { viewModel.adjustVolume(by: 5) })
            }
            
            HStack(spacing: 6) {
                ForEach([0, 25, 50, 75], id: \.self) { p in
                    let isSelected = Int(viewModel.volume.rounded()) == p
                    Button(action: { viewModel.setVolumeValue(Double(p)) }) {
                        Text("\(p)%")
                            .font(.system(size: 10, weight: isSelected ? .semibold : .medium).monospacedDigit())
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(isSelected ? Color.primary : Color.primary.opacity(0.05))
                            .foregroundColor(isSelected ? Color(nsColor: .windowBackgroundColor) : Color.secondary)
                            .cornerRadius(5)
                            .overlay(
                                RoundedRectangle(cornerRadius: 5)
                                    .strokeBorder(isSelected ? Color.clear : Color(nsColor: .separatorColor).opacity(0.3), lineWidth: 0.5)
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
        .cornerRadius(10)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor).opacity(0.4), lineWidth: 0.5))
    }
}

// MARK: - Stepper Button
struct StepperButton: View {
    let icon: String
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(Color.primary.opacity(0.05))
                    .frame(width: 20, height: 20)
                    .overlay(Circle().strokeBorder(Color(nsColor: .separatorColor).opacity(0.4), lineWidth: 0.5))
                
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(.primary)
            }
        }
        .buttonStyle(.plain)
    }
}
