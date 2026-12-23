import CoreGraphics
import DisplayCore
import SwiftUI

struct DisplayControlView: View {
    let display: DisplayInfo
    @ObservedObject var displayManager: DisplayManager
    @ObservedObject var uiState: AppUIState

    private var resolutionSteps: [DisplayModeOption] {
        DisplayModeLogic.uniqueResolutionSteps(
            modes: display.modes,
            hiDPIOnly: uiState.hiDPIOnly,
            preferredRefreshRate: display.currentMode?.refreshRate
        )
    }

    private var activeStepIndex: Int {
        guard let cur = display.currentMode else { return 0 }
        return resolutionSteps.firstIndex(where: {
            $0.width == cur.width && $0.height == cur.height && $0.isHiDPI == cur.isHiDPI
        }) ?? resolutionSteps.firstIndex(where: {
            $0.width == cur.width && $0.height == cur.height
        }) ?? 0
    }

    private var availableRefreshRates: [DisplayModeOption] {
        guard let cur = display.currentMode else { return [] }
        return DisplayModeLogic.refreshRates(
            for: cur.width,
            height: cur.height,
            isHiDPI: cur.isHiDPI,
            in: display.modes
        )
    }

    private var otherOnlineDisplays: [DisplayInfo] {
        displayManager.displays.filter { $0.isOnline && !$0.isDisconnectedSoft && $0.id != display.id }
    }

    var body: some View {
        VStack(spacing: 12) {
            summaryCard
            slidersCard
            ColorControlCard(
                display: display,
                displayManager: displayManager,
                uiState: uiState
            )
            resolutionCard
            actionsCard
        }
    }

    private var summaryCard: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(display.name)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    if display.isMain {
                        tagPill("主屏", color: .blue)
                    }
                    if display.mirrorMasterID != nil {
                        tagPill("镜像", color: .purple)
                    }
                }
                if let mode = display.currentMode {
                    Text("\(mode.resolutionLabel)\(mode.isHiDPI ? " HiDPI" : "") · \(mode.refreshRateLabel) · \(mode.pixelWidth)×\(mode.pixelHeight)px")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Spacer()

            Menu {
                ForEach(DimmingMode.allCases) { mode in
                    Button {
                        displayManager.setDimmingMode(mode, for: display.id)
                    } label: {
                        HStack {
                            Text(mode.displayName)
                            if display.dimmingMode == mode {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Text(display.effectiveControl.badgeText)
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(badgeColor(display.effectiveControl).opacity(0.16), in: Capsule())
                    .foregroundStyle(badgeColor(display.effectiveControl))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("点击切换调光策略")
        }
        .cardStyle()
    }

    private var slidersCard: some View {
        VStack(spacing: 10) {
            ControlSliderRow(
                icon: "sun.max.fill",
                title: "亮度",
                value: Binding(
                    get: { display.brightness },
                    set: { displayManager.setBrightness($0, for: display.id, showOSD: false) }
                )
            )

            if display.ddcSupported {
                ControlSliderRow(
                    icon: "circle.lefthalf.filled",
                    title: "对比度",
                    value: Binding(
                        get: { display.contrast },
                        set: { displayManager.setContrast($0, for: display.id, showOSD: false) }
                    )
                )
            }

            if display.ddcAudioSupported {
                HStack(spacing: 8) {
                    ControlSliderRow(
                        icon: display.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                        title: "显示器音量",
                        value: Binding(
                            get: { display.isMuted ? 0 : display.volume },
                            set: { displayManager.setVolume($0, for: display.id, showOSD: false) }
                        )
                    )
                    Button {
                        displayManager.toggleMute(for: display.id, showOSD: true)
                    } label: {
                        Image(systemName: display.isMuted ? "speaker.slash.fill" : "speaker.wave.2")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 26, height: 26)
                            .background(
                                display.isMuted ? Color.red.opacity(0.16) : Color.primary.opacity(0.07),
                                in: Circle()
                            )
                            .foregroundStyle(display.isMuted ? Color.red : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .help(display.isMuted ? "取消静音" : "静音")
                }
            }
        }
        .cardStyle()
    }

    private var resolutionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("分辨率", systemImage: "aspectratio")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Toggle("仅 HiDPI", isOn: $uiState.hiDPIOnly)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .font(.system(size: 11))
            }

            if resolutionSteps.count > 1 {
                let previewIndex = max(0, min(resolutionSteps.count - 1, uiState.draggingResolutionIndex ?? activeStepIndex))
                let previewMode = resolutionSteps[previewIndex]
                VStack(spacing: 4) {
                    Slider(
                        value: Binding(
                            get: { Double(previewIndex) },
                            set: { newValue in
                                uiState.draggingResolutionIndex = max(0, min(resolutionSteps.count - 1, Int(newValue.rounded())))
                            }
                        ),
                        in: 0...Double(max(1, resolutionSteps.count - 1)),
                        step: 1,
                        onEditingChanged: { editing in
                            if !editing, let idx = uiState.draggingResolutionIndex {
                                uiState.draggingResolutionIndex = nil
                                let clamped = max(0, min(resolutionSteps.count - 1, idx))
                                let target = resolutionSteps[clamped]
                                if target.ioModeID != display.currentMode?.ioModeID {
                                    displayManager.applyMode(target, to: display.id, withRevertGuard: true)
                                }
                            }
                        }
                    )
                    HStack {
                        Text(resolutionSteps.first?.resolutionLabel ?? "")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(previewMode.resolutionLabel)\(previewMode.isHiDPI ? " HiDPI" : "")")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(uiState.draggingResolutionIndex != nil ? Color.orange : Color.accentColor)
                        Spacer()
                        Text(resolutionSteps.last?.resolutionLabel ?? "")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if availableRefreshRates.count > 1 {
                HStack(spacing: 6) {
                    Text("刷新率")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    ForEach(availableRefreshRates) { rateMode in
                        Button {
                            if !rateMode.isCurrent {
                                displayManager.applyMode(rateMode, to: display.id, withRevertGuard: true)
                            }
                        } label: {
                            Text(rateMode.refreshRateLabel)
                                .font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    rateMode.isCurrent ? Color.accentColor : Color.primary.opacity(0.07),
                                    in: Capsule()
                                )
                                .foregroundStyle(rateMode.isCurrent ? Color.white : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            DisclosureGroup(isExpanded: $uiState.showResolutionList) {
                VStack(spacing: 4) {
                    ForEach(resolutionSteps.reversed()) { mode in
                        Button {
                            if mode.ioModeID != display.currentMode?.ioModeID {
                                displayManager.applyMode(mode, to: display.id, withRevertGuard: true)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(mode.resolutionLabel)
                                    .font(.system(size: 12, weight: mode.isCurrent ? .semibold : .regular))
                                    .monospacedDigit()
                                if mode.isHiDPI {
                                    tagPill("HiDPI", color: .indigo)
                                }
                                if mode.isNative {
                                    tagPill("原生", color: .green)
                                }
                                Spacer()
                                Text(mode.refreshRateLabel)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                if mode.isCurrent {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                mode.isCurrent ? Color.accentColor.opacity(0.12) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 4)
            } label: {
                Text("全部可用分辨率 (\(resolutionSteps.count))")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .cardStyle()
    }

    private var actionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("旋转")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                ForEach([0, 90, 180, 270], id: \.self) { angle in
                    Button {
                        displayManager.setRotation(angle, for: display.id, withRevertGuard: true)
                    } label: {
                        Text("\(angle)°")
                            .font(.system(size: 11, weight: .medium))
                            .frame(width: 44, height: 24)
                            .background(
                                display.rotation == angle ? Color.accentColor : Color.primary.opacity(0.07),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                            .foregroundStyle(display.rotation == angle ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                Button {
                    displayManager.toggleBlackout(for: display.id)
                } label: {
                    actionTileLabel(
                        icon: display.isBlackedOut ? "eye.fill" : "moon.fill",
                        title: display.isBlackedOut ? "退出黑屏护屏" : "黑屏护屏",
                        subtitle: display.isBlackedOut ? "按 Esc 亦可退出" : "保留信号不乱布局",
                        active: display.isBlackedOut,
                        activeColor: .purple
                    )
                }
                .buttonStyle(.plain)

                Button {
                    displayManager.setAsMainDisplay(display.id)
                } label: {
                    actionTileLabel(
                        icon: "star.fill",
                        title: display.isMain ? "当前为主屏" : "设为主显示器",
                        subtitle: display.isMain ? "菜单栏所在屏" : "移至主屏原点",
                        active: display.isMain,
                        activeColor: .blue
                    )
                }
                .buttonStyle(.plain)
                .disabled(display.isMain)

                if !otherOnlineDisplays.isEmpty {
                    Menu {
                        if display.mirrorMasterID != nil {
                            Button("停止镜像（扩展模式）") {
                                displayManager.setMirroring(displayID: display.id, masterID: nil)
                            }
                        }
                        ForEach(otherOnlineDisplays) { other in
                            Button("镜像到 \(other.name)") {
                                displayManager.setMirroring(displayID: display.id, masterID: other.id)
                            }
                        }
                    } label: {
                        actionTileLabel(
                            icon: "rectangle.on.rectangle",
                            title: display.mirrorMasterID != nil ? "镜像中" : "镜像显示器",
                            subtitle: display.mirrorMasterID != nil ? "点击切回扩展" : "选择目标主屏",
                            active: display.mirrorMasterID != nil,
                            activeColor: .indigo
                        )
                    }
                    .menuStyle(.borderlessButton)
                }

                Button {
                    displayManager.softDisconnect(display.id)
                } label: {
                    actionTileLabel(
                        icon: "bolt.slash.fill",
                        title: "软断开显示器",
                        subtitle: displayManager.canSoftDisconnectAny ? "可随时一键重连" : "单屏时禁用防黑屏",
                        active: false,
                        activeColor: .orange
                    )
                }
                .buttonStyle(.plain)
                .disabled(!displayManager.canSoftDisconnectAny)
                .opacity(displayManager.canSoftDisconnectAny ? 1.0 : 0.5)
            }
        }
        .cardStyle()
    }

    private func actionTileLabel(icon: String, title: String, subtitle: String, active: Bool, activeColor: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(active ? activeColor : .secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            active ? activeColor.opacity(0.14) : Color.primary.opacity(0.05),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }

    private func tagPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    private func badgeColor(_ kind: EffectiveControlKind) -> Color {
        switch kind {
        case .appleNative: return .green
        case .ddcHardware: return .blue
        case .ddcPlusSoftware: return .teal
        case .software: return .orange
        }
    }
}

struct ControlSliderRow: View {
    let icon: String
    let title: String
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                Spacer()
                Text("\(Int((value * 100).rounded()))%")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: $value, in: 0...1)
                .controlSize(.small)
        }
    }
}

extension View {
    func cardStyle() -> some View {
        self
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
            )
    }
}
