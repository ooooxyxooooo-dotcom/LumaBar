import DisplayCore
import SwiftUI

struct ColorControlCard: View {
    let display: DisplayInfo
    @ObservedObject var displayManager: DisplayManager
    @ObservedObject var uiState: AppUIState

    private var activeProfileName: String {
        guard let activePath = display.activeColorProfilePath,
              let match = display.availableColorProfiles.first(where: { $0.path == activePath }) else {
            return "出厂默认"
        }
        return match.name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("色彩与影调", systemImage: "paintpalette.fill")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if !display.softwareColor.isNeutral {
                    Button("重置") {
                        displayManager.resetSoftwareColor(for: display.id)
                    }
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
                }
            }

            // Quick color mode pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(QuickColorPreset.allCases) { preset in
                        let isSelected = abs(display.softwareColor.colorTempKelvin - preset.settings.colorTempKelvin) < 80
                            && abs(display.softwareColor.gamma - preset.settings.gamma) < 0.03
                            && abs(display.softwareColor.highlights - preset.settings.highlights) < 0.03
                            && abs(display.softwareColor.shadows - preset.settings.shadows) < 0.03
                            && abs(display.softwareColor.contrast - preset.settings.contrast) < 0.03
                        Button {
                            displayManager.applyQuickColorPreset(preset, for: display.id)
                        } label: {
                            Text(preset.label)
                                .font(.system(size: 10.5, weight: .medium))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    isSelected ? Color.accentColor : Color.primary.opacity(0.07),
                                    in: Capsule()
                                )
                                .foregroundStyle(isSelected ? Color.white : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Live 32-point RGB tone curve preview
            ToneCurvePreviewView(color: display.softwareColor)
                .frame(height: 54)

            // Primary sliders: Color Temp, Highlights, Shadows, Gamma
            sliderRow(
                icon: "thermometer.sun.fill",
                iconColor: .orange,
                title: "色温",
                badge: "\(Int(display.softwareColor.colorTempKelvin.rounded())) K",
                value: Binding(
                    get: { display.softwareColor.colorTempKelvin },
                    set: { updateColor { $0.colorTempKelvin = $1 } ($0) }
                ),
                range: 2700...9500,
                step: 50
            )

            sliderRow(
                icon: "sun.max.circle.fill",
                iconColor: .yellow,
                title: "高光",
                badge: signedPercent(display.softwareColor.highlights),
                value: Binding(
                    get: { display.softwareColor.highlights },
                    set: { updateColor { $0.highlights = $1 } ($0) }
                ),
                range: -1.0...1.0,
                step: 0.02
            )

            sliderRow(
                icon: "moon.circle.fill",
                iconColor: .indigo,
                title: "阴影",
                badge: signedPercent(display.softwareColor.shadows),
                value: Binding(
                    get: { display.softwareColor.shadows },
                    set: { updateColor { $0.shadows = $1 } ($0) }
                ),
                range: -1.0...1.0,
                step: 0.02
            )

            sliderRow(
                icon: "circle.righthalf.filled",
                iconColor: .secondary,
                title: "伽马 (Gamma)",
                badge: String(format: "%.2f", display.softwareColor.gamma),
                value: Binding(
                    get: { display.softwareColor.gamma },
                    set: { updateColor { $0.gamma = $1 } ($0) }
                ),
                range: 0.60...1.60,
                step: 0.02
            )

            // Collapsible fine tone controls: Whites, Blacks, S-curve Contrast, Tint
            DisclosureGroup(isExpanded: $uiState.showFineTone) {
                VStack(spacing: 8) {
                    sliderRow(
                        icon: "circle.fill",
                        iconColor: .primary,
                        title: "白场 (Whites)",
                        badge: signedPercent(display.softwareColor.whites),
                        value: Binding(
                            get: { display.softwareColor.whites },
                            set: { updateColor { $0.whites = $1 } ($0) }
                        ),
                        range: -0.5...0.5,
                        step: 0.02
                    )
                    sliderRow(
                        icon: "circle.inset.filled",
                        iconColor: .secondary,
                        title: "黑位 (Blacks)",
                        badge: signedPercent(display.softwareColor.blacks),
                        value: Binding(
                            get: { display.softwareColor.blacks },
                            set: { updateColor { $0.blacks = $1 } ($0) }
                        ),
                        range: -0.5...0.5,
                        step: 0.02
                    )
                    sliderRow(
                        icon: "circle.lefthalf.filled.inverse",
                        iconColor: .secondary,
                        title: "软件对比度",
                        badge: signedPercent(display.softwareColor.contrast),
                        value: Binding(
                            get: { display.softwareColor.contrast },
                            set: { updateColor { $0.contrast = $1 } ($0) }
                        ),
                        range: -0.5...0.5,
                        step: 0.02
                    )
                    sliderRow(
                        icon: "drop.halffull",
                        iconColor: .pink,
                        title: "色调 (绿↔品红)",
                        badge: signedPercent(display.softwareColor.tint),
                        value: Binding(
                            get: { display.softwareColor.tint },
                            set: { updateColor { $0.tint = $1 } ($0) }
                        ),
                        range: -0.5...0.5,
                        step: 0.02
                    )
                }
                .padding(.top, 6)
            } label: {
                Text("精细影调（白场 / 黑位 / 对比度 / 色调）")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            // Collapsible RGB & Hardware DDC section
            DisclosureGroup(isExpanded: $uiState.showAdvancedRGB) {
                VStack(alignment: .leading, spacing: 8) {
                    if display.ddcColorSupported {
                        HStack {
                            Text("硬件 DDC 色温预设")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Menu {
                                ForEach(DDCColorPresetOption.allCases) { option in
                                    Button {
                                        displayManager.setDDCColorPreset(option.rawValue, for: display.id)
                                    } label: {
                                        HStack {
                                            Text(option.label)
                                            if display.ddcColorPreset == option.rawValue {
                                                Image(systemName: "checkmark")
                                            }
                                        }
                                    }
                                }
                            } label: {
                                let label = DDCColorPresetOption(rawValue: display.ddcColorPreset ?? 0)?.label ?? "预设"
                                Text(label)
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }

                        rgbSliderRow(
                            label: "红 (DDC)",
                            color: .red,
                            value: Binding(
                                get: { display.ddcRedGain },
                                set: { displayManager.setDDCRGBGain(red: $0, for: display.id) }
                            )
                        )
                        rgbSliderRow(
                            label: "绿 (DDC)",
                            color: .green,
                            value: Binding(
                                get: { display.ddcGreenGain },
                                set: { displayManager.setDDCRGBGain(green: $0, for: display.id) }
                            )
                        )
                        rgbSliderRow(
                            label: "蓝 (DDC)",
                            color: .blue,
                            value: Binding(
                                get: { display.ddcBlueGain },
                                set: { displayManager.setDDCRGBGain(blue: $0, for: display.id) }
                            )
                        )
                    } else {
                        rgbSliderRow(
                            label: "红增益",
                            color: .red,
                            value: Binding(
                                get: { display.softwareColor.redGain },
                                set: { updateColor { $0.redGain = $1 } ($0) }
                            ),
                            range: 0.20...1.0
                        )
                        rgbSliderRow(
                            label: "绿增益",
                            color: .green,
                            value: Binding(
                                get: { display.softwareColor.greenGain },
                                set: { updateColor { $0.greenGain = $1 } ($0) }
                            ),
                            range: 0.20...1.0
                        )
                        rgbSliderRow(
                            label: "蓝增益",
                            color: .blue,
                            value: Binding(
                                get: { display.softwareColor.blueGain },
                                set: { updateColor { $0.blueGain = $1 } ($0) }
                            ),
                            range: 0.20...1.0
                        )
                    }

                    if display.ddcSharpnessSupported {
                        Divider().opacity(0.35)
                        rgbSliderRow(
                            label: "锐度 (DDC)",
                            color: .teal,
                            value: Binding(
                                get: { display.ddcSharpness },
                                set: { displayManager.setDDCSharpness($0, for: display.id) }
                            )
                        )
                    }
                }
                .padding(.top, 6)
            } label: {
                Text(display.ddcColorSupported ? "高级：硬件 DDC RGB & 锐度" : "高级：RGB 三通道微调")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            // ColorSync ICC Profile picker
            if !display.availableColorProfiles.isEmpty {
                Divider().opacity(0.4)
                HStack(spacing: 8) {
                    Text("色彩配置")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Menu {
                        Button("恢复出厂默认配置") {
                            displayManager.setColorProfile(path: nil, for: display.id)
                        }
                        Divider()
                        ForEach(display.availableColorProfiles) { profile in
                            Button {
                                displayManager.setColorProfile(
                                    path: profile.isFactoryDefault ? nil : profile.path,
                                    for: display.id
                                )
                            } label: {
                                HStack {
                                    Text(profile.name)
                                    if display.activeColorProfilePath == profile.path {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(activeProfileName)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .menuStyle(.borderlessButton)
                    .frame(maxWidth: 210, alignment: .trailing)
                }
            }
        }
        .cardStyle()
    }

    private func updateColor(_ mutate: @escaping (inout SoftwareColorSettings, Double) -> Void) -> (Double) -> Void {
        return { newVal in
            var next = display.softwareColor
            mutate(&next, newVal)
            displayManager.setSoftwareColor(next, for: display.id)
        }
    }

    private func signedPercent(_ val: Double) -> String {
        let pct = Int((val * 100).rounded())
        if pct > 0 { return "+\(pct)%" }
        return "\(pct)%"
    }

    private func sliderRow(
        icon: String,
        iconColor: Color,
        title: String,
        badge: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(iconColor)
                    .frame(width: 14)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                Spacer()
                Text(badge)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: value, in: range, step: step)
                .controlSize(.small)
        }
    }

    private func rgbSliderRow(
        label: String,
        color: Color,
        value: Binding<Double>,
        range: ClosedRange<Double> = 0...1
    ) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 10.5))
                .frame(width: 60, alignment: .leading)
            Slider(value: value, in: range)
                .controlSize(.small)
            Text("\(Int((value.wrappedValue * 100).rounded()))%")
                .font(.system(size: 10.5, design: .rounded))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 34, alignment: .trailing)
        }
    }
}

private struct ToneCurvePreviewView: View {
    let color: SoftwareColorSettings

    var body: some View {
        let lut = ColorAdjustmentLogic.buildTransferLUT(brightnessGammaScale: 1.0, color: color, tableSize: 64)
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.05))

                // Subtle grid & linear reference
                Path { path in
                    for frac in [0.25, 0.5, 0.75] {
                        path.move(to: CGPoint(x: w * frac, y: 0))
                        path.addLine(to: CGPoint(x: w * frac, y: h))
                        path.move(to: CGPoint(x: 0, y: h * frac))
                        path.addLine(to: CGPoint(x: w, y: h * frac))
                    }
                }
                .stroke(Color.primary.opacity(0.07), lineWidth: 0.7)

                Path { path in
                    path.move(to: CGPoint(x: 0, y: h))
                    path.addLine(to: CGPoint(x: w, y: 0))
                }
                .stroke(Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                curvePath(values: lut.red, width: w, height: h)
                    .stroke(Color.red.opacity(0.75), lineWidth: 1.2)
                curvePath(values: lut.green, width: w, height: h)
                    .stroke(Color.green.opacity(0.75), lineWidth: 1.2)
                curvePath(values: lut.blue, width: w, height: h)
                    .stroke(Color.blue.opacity(0.80), lineWidth: 1.2)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
    }

    private func curvePath(values: [Float], width: CGFloat, height: CGFloat) -> Path {
        Path { path in
            guard values.count >= 2 else { return }
            let step = max(1, values.count / 32)
            var started = false
            for idx in stride(from: 0, to: values.count, by: step) {
                let x = width * CGFloat(idx) / CGFloat(values.count - 1)
                let y = height * (1.0 - CGFloat(values[idx]))
                if !started {
                    path.move(to: CGPoint(x: x, y: y))
                    started = true
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
            let lastIdx = values.count - 1
            path.addLine(to: CGPoint(x: width, y: height * (1.0 - CGFloat(values[lastIdx]))))
        }
    }
}
