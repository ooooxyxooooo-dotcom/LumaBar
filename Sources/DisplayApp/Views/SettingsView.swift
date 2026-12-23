import DisplayCore
import ServiceManagement
import SwiftUI

@MainActor
final class SettingsViewState: ObservableObject {
    @Published var launchAtLogin: Bool
    @Published var launchAtLoginError: String?
    @Published var hasAccessibility: Bool
    @Published var interceptBrightness: Bool
    @Published var interceptVolume: Bool

    init() {
        self.launchAtLogin = SMAppService.mainApp.status == .enabled
        self.hasAccessibility = MediaKeyInterceptor.hasAccessibilityPermission(prompt: false)
        self.interceptBrightness = UserDefaults.standard.object(forKey: "LumaBar.interceptBrightnessKeys") as? Bool ?? true
        self.interceptVolume = UserDefaults.standard.object(forKey: "LumaBar.interceptVolumeKeys") as? Bool ?? false
    }

    func refreshStatus() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
        hasAccessibility = MediaKeyInterceptor.hasAccessibilityPermission(prompt: false)
    }
}

struct SettingsView: View {
    @ObservedObject var displayManager: DisplayManager
    let mediaKeyInterceptor: MediaKeyInterceptor
    @ObservedObject var viewState: SettingsViewState

    var body: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Label("通用", systemImage: "switch.2")
                    .font(.system(size: 12, weight: .semibold))

                Toggle("开机自动启动", isOn: $viewState.launchAtLogin)
                    .font(.system(size: 12))
                    .onChange(of: viewState.launchAtLogin) { _, enabled in
                        do {
                            if enabled {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                            viewState.launchAtLoginError = nil
                        } catch {
                            viewState.launchAtLoginError = "需要位于「应用程序」目录后方可注册开机启动。"
                            viewState.launchAtLogin = (SMAppService.mainApp.status == .enabled)
                        }
                    }

                if let err = viewState.launchAtLoginError {
                    Text(err)
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                }
            }
            .cardStyle()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("硬件快捷键接管", systemImage: "keyboard")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text(viewState.hasAccessibility ? "已授权" : "未授权")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background((viewState.hasAccessibility ? Color.green : Color.orange).opacity(0.16), in: Capsule())
                        .foregroundStyle(viewState.hasAccessibility ? .green : .orange)
                }

                Text("通过辅助功能权限监听 F1/F2 亮度键与音量键，自动控制鼠标所在显示器并弹出 OSD。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)

                Toggle("接管亮度键（F1 / F2）", isOn: $viewState.interceptBrightness)
                    .font(.system(size: 12))
                    .onChange(of: viewState.interceptBrightness) { _, newValue in
                        UserDefaults.standard.set(newValue, forKey: "LumaBar.interceptBrightnessKeys")
                        mediaKeyInterceptor.isBrightnessEnabled = newValue
                    }

                Toggle("接管音量键（控制显示器音量）", isOn: $viewState.interceptVolume)
                    .font(.system(size: 12))
                    .onChange(of: viewState.interceptVolume) { _, newValue in
                        UserDefaults.standard.set(newValue, forKey: "LumaBar.interceptVolumeKeys")
                        mediaKeyInterceptor.isVolumeEnabled = newValue
                    }

                HStack(spacing: 8) {
                    Button("打开辅助功能设置") {
                        MediaKeyInterceptor.openAccessibilitySettings()
                    }
                    .controlSize(.small)
                    Button("重新检查") {
                        viewState.hasAccessibility = MediaKeyInterceptor.hasAccessibilityPermission(prompt: false)
                        mediaKeyInterceptor.startIfPermitted()
                    }
                    .controlSize(.small)
                }
            }
            .cardStyle()

            VStack(alignment: .leading, spacing: 8) {
                Label("安全与恢复", systemImage: "shield.lefthalf.filled")
                    .font(.system(size: 12, weight: .semibold))

                Text("如软件调光或黑屏遮罩异常，可一键清除所有遮罩并恢复系统默认色彩配置。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)

                Button("恢复所有显示器的色彩与遮罩") {
                    displayManager.resetAllSoftwareDimming()
                }
                .controlSize(.small)
            }
            .cardStyle()
        }
    }
}
