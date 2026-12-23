import AppKit
import DisplayCore
import SwiftUI

struct PopoverRootView: View {
    @ObservedObject var displayManager: DisplayManager
    @ObservedObject var presetStore: PresetStore
    @ObservedObject var uiState: AppUIState
    @ObservedObject var settingsState: SettingsViewState
    let mediaKeyInterceptor: MediaKeyInterceptor

    private var selectedDisplay: DisplayInfo? {
        if let id = displayManager.selectedDisplayID,
           let found = displayManager.displays.first(where: { $0.id == id }) {
            return found
        }
        return displayManager.displays.first
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.6)

            if let pending = displayManager.revertPending {
                revertBanner(pending)
                Divider().opacity(0.6)
            }

            if let status = displayManager.lastStatusMessage, !status.isEmpty {
                statusToast(status)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 12) {
                    if uiState.showingSettings {
                        SettingsView(
                            displayManager: displayManager,
                            mediaKeyInterceptor: mediaKeyInterceptor,
                            viewState: settingsState
                        )
                    } else if let display = selectedDisplay {
                        if display.isDisconnectedSoft {
                            disconnectedCard(display)
                        } else {
                            DisplayControlView(
                                display: display,
                                displayManager: displayManager,
                                uiState: uiState
                            )
                        }
                        PresetsSectionView(
                            displayManager: displayManager,
                            presetStore: presetStore,
                            uiState: uiState
                        )
                    } else {
                        Text("未检测到显示器")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 40)
                    }
                }
                .padding(12)
            }

            Divider().opacity(0.6)
            footerBar
        }
        .frame(width: 360, height: 600)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(displayManager.displays) { display in
                        Button {
                            uiState.showingSettings = false
                            displayManager.selectedDisplayID = display.id
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: display.isBuiltin ? "laptopcomputer" : "display")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(display.name)
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                                if display.isDisconnectedSoft {
                                    Circle()
                                        .fill(Color.orange)
                                        .frame(width: 6, height: 6)
                                } else if display.isBlackedOut {
                                    Circle()
                                        .fill(Color.purple)
                                        .frame(width: 6, height: 6)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                !uiState.showingSettings && display.id == selectedDisplay?.id
                                ? Color.accentColor.opacity(0.18)
                                : Color.primary.opacity(0.06),
                                in: Capsule()
                            )
                            .foregroundStyle(
                                !uiState.showingSettings && display.id == selectedDisplay?.id
                                ? Color.accentColor
                                : Color.primary
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Button {
                displayManager.refreshDisplays()
                displayManager.lastStatusMessage = nil
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .help("刷新显示器与 DDC 状态")

            Button {
                uiState.showingSettings.toggle()
                if uiState.showingSettings {
                    settingsState.refreshStatus()
                }
            } label: {
                Image(systemName: uiState.showingSettings ? "slider.horizontal.3" : "gearshape.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .background(
                        uiState.showingSettings ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06),
                        in: Circle()
                    )
                    .foregroundStyle(uiState.showingSettings ? Color.accentColor : Color.primary)
            }
            .buttonStyle(.plain)
            .help(uiState.showingSettings ? "返回控制面板" : "设置与快捷键")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func revertBanner(_ pending: RevertPendingState) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("\(pending.displayName)：\(pending.description)")
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(2)
            }
            HStack {
                Text("\(pending.remainingSeconds) 秒后自动恢复原设置")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Button("恢复") {
                    displayManager.revertPendingChange()
                }
                .controlSize(.small)
                Button("保留") {
                    displayManager.confirmPendingChange()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(Color.orange.opacity(0.12))
    }

    private func statusToast(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Color.accentColor)
            Text(text)
                .font(.system(size: 11))
                .lineLimit(2)
            Spacer()
            Button {
                displayManager.lastStatusMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.08))
    }

    private func disconnectedCard(_ display: DisplayInfo) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "display.trianglebadge.exclamationmark")
                .font(.system(size: 28))
                .foregroundStyle(.orange)
            Text("\(display.name) 已软断开")
                .font(.headline)
            Text("点击下方按钮重新启用此显示器信号。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("重新连接") {
                displayManager.reconnect(display.id)
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var footerBar: some View {
        HStack {
            Text("LumaBar")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer()
            if !presetStore.presets.isEmpty {
                Menu("预设") {
                    ForEach(presetStore.presets) { preset in
                        Button(preset.name) {
                            displayManager.applyPreset(preset)
                        }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .font(.system(size: 11))
            }
            Button("退出") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.leading, 8)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
