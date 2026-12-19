# AULU F75 Light 1.0

[下载 / Download](https://github.com/hpu339/aula-f75-macos/releases) · [简体中文](#简体中文) · [English](#english)

## 简体中文

这款非官方 macOS 应用让狼蛛 AULA F75 的整块键盘显示 VS Code 中的 Codex 任务状态。任务结束后，键盘恢复之前的灯效。你也可以组合音乐律动、按键涟漪和呼吸灯，并在主窗口或菜单栏切换中英文。

本版改进了蓝牙灯光覆盖和 2.4 GHz 接收器的发包节奏，新增应用图标，并修复了切换到英文后预设、配色仍显示中文的问题。

### 安装与使用

1. 在 GitHub Releases 的 **Assets** 下下载 `AULU-F75-Light-1.0.dmg`。需要 macOS 13 或更高版本。安装包包含 Apple Silicon 和 Intel 两种架构，已在 Apple Silicon 上运行，Intel 尚待实机验证。
2. 打开 DMG，将 **AULU F75 Light** 拖到 **Applications（应用程序）**，推出磁盘映像，再从“应用程序”启动。此版本采用临时签名，未经 Apple 公证。若 macOS 阻止首次打开，请确认下载来源后，在“系统设置 → 隐私与安全性”中选择“仍要打开”。
3. 在“隐私与安全性 → 输入监控”中允许 **AULU F75 Light**，然后退出并重新打开。使用音乐律动时，还需允许“屏幕与系统音频录制”。
4. 通过 USB、蓝牙或 2.4 GHz 接收器连接键盘。保持“跟随 Codex”开启，在 VS Code 的 Codex 中发起任务。关闭主窗口后，应用会在菜单栏继续运行。

应用从本机 Codex 会话文件读取任务状态。黄色授权灯需要额外配置下方的 `PermissionRequest` Hook。授权操作仍由你在 Codex 中完成。

**已知问题**　部分键盘在 2.4 GHz 下的 C、V、N、M、↓、→ 灯位可能异常。遇到此问题时可切换到 USB 或蓝牙。

## English

This unofficial macOS app uses the full AULA F75 keyboard to show what Codex is doing in VS Code. When a task ends, the previous lighting resumes. You can also mix music effects, typing ripples and breathing, and switch between English and Simplified Chinese in the window or menu bar.

This release improves Bluetooth lighting coverage, adjusts packet timing for the 2.4 GHz receiver, adds an app icon and fixes stale Chinese selections in **Preset** and **Colours** after switching to English.

### Installation and use

1. Download `AULU-F75-Light-1.0.dmg` from **Assets** on this release. Requires macOS 13 or later. The universal build has been run on Apple Silicon. Intel hardware is untested.
2. Open the DMG, drag **AULU F75 Light** to **Applications**, eject the disk image and launch the app from Applications. This build is ad hoc signed and has no Apple notarization. If macOS blocks the first launch, verify the download source before choosing **Open Anyway** in **System Settings → Privacy & Security**.
3. In **Privacy & Security → Input Monitoring**, enable **AULU F75 Light**, then quit and reopen it. Music effects also need **Screen & System Audio Recording**.
4. Connect the keyboard over USB, Bluetooth or the 2.4 GHz receiver. Leave **Follow Codex** enabled and start a Codex task in VS Code. Closing the window keeps the app running in the menu bar.

The app reads task status from local Codex session files. The yellow approval light requires the `PermissionRequest` hook below. You make approval decisions in Codex.

**Known issue**　On some keyboards, C, V, N, M, ↓ and → may light incorrectly over 2.4 GHz. Try USB or Bluetooth if affected.

## 灯效对照 / Lighting guide

| 状态 / Status | 默认灯效 / Default lighting |
| --- | --- |
| 工作中 / Working | 蓝色呼吸 / Blue breathing |
| 等待授权 / Approval | 黄色持续闪烁 / Flashing yellow |
| 已完成 / Completed | 绿色闪 3 次 / 3 green flashes |
| 错误 / Error | 红色快闪 8 次 / 8 rapid red flashes |
| 已中断 / Interrupted | 橙色闪 2 次 / 2 orange flashes |
| 空闲 / Idle | 恢复原灯效 / Previous lighting resumes |

## 可选授权灯 / Optional approval light

将以下配置加入 `~/.codex/hooks.json`。已有其他 Hook 时，将示例中的规则合并到 `hooks.PermissionRequest` 数组。若已有 F75 规则，更新其 `command` 路径即可。保存后在 Codex 的 **Review hooks** 中审核该命令。

Add the following configuration to `~/.codex/hooks.json`. If you already use hooks, append the rule to the `hooks.PermissionRequest` array. If you already have an F75 rule, update its `command` path. Save the file and review the command in Codex under **Review hooks**.

```json
{
  "hooks": {
    "PermissionRequest": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "'/Applications/AULU F75 Light.app/Contents/Helpers/F75CodexApprovalHook'",
            "timeout": 2
          }
        ]
      }
    ]
  }
}
```

## 文件校验 / File verification

```text
SHA-256  AULU-F75-Light-1.0.dmg
9b2dd14b8201710c0a44458ad07a1d5de8eb618d524bf73ecd703d0118d600f8
```
