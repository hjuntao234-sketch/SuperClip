# SuperClip

[中文](README.md) · [Build and tests](docs/development.md) · [MIT](LICENSE)

A menu bar clipboard manager for Apple silicon Macs. SuperClip is written in Swift and AppKit. The app interface is in Simplified Chinese.

**Paste first. Pick an earlier clip if you need it.** Paste with **⌘V**, release Command and press **↓** within five seconds. Use the arrow keys to browse first lines. Press Return to replace just the pasted span with the selected plain text, including any additional lines. That clip becomes the next default paste. Esc keeps the original paste.

<p align="center">
  <img src="docs/images/choose.png" width="48%" alt="Practice view showing earlier clips by first line">
  <img src="docs/images/replaced.png" width="48%" alt="The selected two-line clip after replacement">
</p>

## Search fields in 1.4.2

In a recognized search field, **↓** goes to the app's suggestions. To open SuperClip after ⌘V, release Command and press **↑** followed by **↓** within **0.4 seconds**. Complete both keys within the five-second paste window. A lone ↑ may be delayed up to 0.4 seconds and is returned only while the same control is focused. An editor with no recognizable search hints can still use the regular ↓ shortcut. Choose **试试搜索栏** in the built-in practice panel to try both paths without running a search.

Version 1.4.2 recognizes the central “Ask Google” field on Chrome’s New Tab page in addition to the search box on the Google website. The special New Tab labels are checked only in supported Chromium browsers. Press Up first. Once you press Down on its own, suggestions belong to the site for the rest of that paste. Select the pasted text and paste again to restart.

## Build from source

Use an Apple silicon Mac, a native arm64 terminal and the Xcode command line tools with a macOS 15.4 or newer SDK. The deployment target is macOS 14. No external package manager is required.

```sh
git clone https://github.com/hjuntao234-sketch/SuperClip.git
cd SuperClip
./build.sh
open dist
```

Move **超级剪贴板.app** to Applications before opening it. The build uses a local ad hoc signature. This release ships source only. Rebuilding can require renewed Accessibility permission. Use `./build.sh test` to run isolated checks in a logged-in Mac desktop session.

1. Try **试用示例** (sample history) or choose **仅本次运行** (session only) and **开始记录** (start recording). Recording starts with your next copy.
2. For inline replacement, right-click the menu bar icon, open **粘贴后换一条…** and choose **允许辅助功能…** to grant Accessibility access. You can skip this for manual history. Copy two different ordinary text snippets, then try the shortcut in a blank document.
3. Look for the picker before pressing Return. A missing picker can leave the host app in charge of Return, including sending messages. **仅复制** means copy only. Select the pasted text yourself and press ⌘V. Right-click the menu bar icon and choose **检查换贴状态…** for a local status message.

## History and privacy

- **Control + Option + V** opens searchable history. Return copies an item. Shift + Return copies plain text or file paths. Files stay at their original locations.
- **开始连拷** starts an ordered collection. Press **Control + Option + N** to take the next clip, then ⌘V to paste it. Quitting clears the queue.
- Pause before copying anything sensitive. Use **⌘R** in the history panel or **暂停记录** in the menu bar menu. Filters can miss secrets.
- Session-only storage is the default. Optional seven-day storage uses AES-GCM with a local Keychain key. Favorites last until removed in this mode. The app has no built-in sync or analytics. The system clipboard is separate.

For a reproducible bug report, use synthetic text, name the field type and describe the picker status. Keep personal history and screenshots of private data out of public issues.
