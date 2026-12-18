# Pull Request Submission Draft

## Target

- **Base:** `raghavt20/aula-f75-macos` → `main`
- **Source:** `hpu339/aula-f75-macos` → `feature/ai-status-light`
- **Suggested title:** Add Codex status lighting and Chinese localization

## Description (ready to paste)

### Summary

- Add optional Codex status lighting for working, permission requests, completion, errors, and interruptions.
- Bundle a small `PermissionRequest` hook helper. It signals the running app and leaves the approval decision with Codex.
- Preserve the existing music lighting while a Codex status is shown, then resume it when Codex returns to idle.
- Add a persistent English / Simplified Chinese language switch.
- Remove the manual AI status demo controls and the test-app build variant.
- Rename the app to **F75 Light Studio** (localized as **F75 灯效工作台**) while retaining the existing bundle identifier and settings location.
- Keep the recent Bluetooth and 2.4 GHz lighting improvements.

### Validation

- `./build.sh` — succeeded on macOS and produced a universal app bundle.
- `codesign --verify --deep --strict "F75 Light Studio.app"` — passed.
- `plutil -lint` on the app Info.plist and Chinese localization — passed.
- `git diff --check` — passed.
- Manual status-light effects were confirmed in the earlier test build. Automatic Codex session detection has not yet been re-tested on the renamed production build.

### Known limitation

On the author's AULA F75 setup, some keys can still light incorrectly over 2.4 GHz (C, V, N, M, and the Down/Right arrow keys). USB works as expected; Bluetooth was reported working after the earlier mapping changes. Wireless per-key mapping may vary across keyboard or receiver revisions.

## 中文备注

本文档是 PR 草稿，不代表已经提交或推送。当前本地分支为 `feature/ai-status-light`，包含未提交的工作区改动；提交前还需要 review 并 commit。`~/.codex/hooks.json` 是本机配置，不属于仓库提交。上述验证只记录已经执行的构建和静态检查；正式版 Codex 自动监听尚未进行实机联调。
