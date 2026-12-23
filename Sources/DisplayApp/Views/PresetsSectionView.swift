import DisplayCore
import SwiftUI

struct PresetsSectionView: View {
    @ObservedObject var displayManager: DisplayManager
    @ObservedObject var presetStore: PresetStore
    @ObservedObject var uiState: AppUIState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("配置预设", systemImage: "square.stack.3d.up")
                .font(.system(size: 12, weight: .semibold))

            HStack(spacing: 6) {
                TextField("输入预设名称（如：办公 / 电影）", text: $uiState.presetName)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                Button("保存") {
                    presetStore.savePreset(name: uiState.presetName, from: displayManager.displays)
                    uiState.presetName = ""
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
            }

            if presetStore.presets.isEmpty {
                Text("暂无预设，可保存当前分辨率、刷新率、旋转角与亮度。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 4) {
                    ForEach(presetStore.presets) { preset in
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(preset.name)
                                    .font(.system(size: 11, weight: .semibold))
                                Text("\(preset.entries.count) 台显示器")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("应用") {
                                displayManager.applyPreset(preset)
                            }
                            .controlSize(.small)
                            Button {
                                presetStore.deletePreset(id: preset.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("删除预设")
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
            }
        }
        .cardStyle()
    }
}
