# LumaBar

[English](README.md) · [简体中文](README.zh-CN.md)

轻量、原生的 macOS 菜单栏显示器管理工具。基于 **SwiftUI + AppKit** 构建，**零第三方依赖**，无需安装完整 Xcode 即可用 SwiftPM 编译打包。

集成了 Apple Silicon **DDC/CI 硬件控制**、**HiDPI 分辨率切换**、**256 点 RGB 影调曲线 LUT 调色**、**ColorSync ICC 配置切换**、**黑屏护屏** 与 **多屏预设**。

## 核心功能

- **硬件 DDC/CI 控制（Apple Silicon `IOAVService`）**
  - 亮度（`0x10`）、对比度（`0x12`）、音量（`0x62`）、静音（`0x8D`）、锐度（`0x87`）
  - 硬件色温预设（`0x14`：sRGB / 5000K / 6500K / 7500K / 9300K / 用户）与 RGB 增益（`0x16` / `0x18` / `0x1A`）
  - 多屏 EDID 精准匹配、全异步非阻塞探测、50ms 写合并防抖与滑块防回弹保护
- **256 点影调曲线 LUT 调色**
  - 实时 RGB 影调曲线预览
  - 快捷预设：标准、阅读、护眼、夜间、影院、冷色
  - 支持色温（2700K–9500K）、高光、阴影、伽马、白场、黑位、软件对比度（S 曲线）、色调（绿↔品红）与三通道增益
  - 所有显示器处于中性状态时自动调用 `CGDisplayRestoreColorSyncSettings()`，不覆盖 ICC 自带 `vcgt` 校准表
- **ColorSync ICC 色彩配置**
  - 按显示器枚举系统已安装的 `mntr` 描述文件，一键切换与恢复出厂默认
- **分辨率、HiDPI 与布局**
  - 拖动预览、松手生效的分辨率滑块（避免拖动过程连闪）
  - 仅 HiDPI 过滤、刷新率快捷切换、旋转（`0°` / `90°` / `180°` / `270°`）、主屏与镜像切换
  - 10 秒自动回滚保护（连续切换仍保留最初分辨率）
- **安全与效率**
  - **黑屏护屏**：保留信号不打乱窗口布局，按 `Esc` 立即退出
  - **软断开 / 重连**：单屏活跃时自动禁用，防止误断黑屏
  - **配置预设**：持久化到 `~/Library/Application Support/LumaBar/presets.json`
  - **可选媒体键接管**：接管 `F1`/`F2` 亮度键与显示器音量键，带毛玻璃 OSD 提示条
  - **休眠唤醒恢复**：唤醒后自动刷新 DDC 句柄并恢复 LUT 与遮罩

## 环境要求

- macOS 15.0+（外接 DDC/CI 硬件控制需 Apple Silicon）
- Swift Command Line Tools（`xcode-select --install`），**无需 Xcode.app**

## 构建与运行

```bash
# 运行零依赖核心自测
swift run DisplayCoreSelfTest

# 编译 release、生成图标并打包签名 dist/LumaBar.app
bash scripts/build_app.sh

# 启动应用
open dist/LumaBar.app
```

安装到应用程序目录：

```bash
cp -R dist/LumaBar.app /Applications/LumaBar.app
```

## 权限与说明

- 采用 **非沙盒** 构建（App Sandbox 会拦截 DDC/CI `IOAVService` 与私有显示框架）。
- 仅在开启「硬件快捷键接管」时需要授予「辅助功能」权限。
- 「开机自动启动」需将应用放入 `/Applications` 后生效。
- 本项目不包含虚拟显示器功能。

## 开源协议

[MIT](LICENSE)
