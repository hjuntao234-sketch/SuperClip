# 构建与测试 · Building SuperClip

[中文首页](../README.md) · [English](../README.en.md) · [使用指南](guide.md)

## 本地构建

在已登录图形桌面的 Apple 芯片 Mac 上，用原生 arm64 终端进入仓库根目录。脚本调用 Apple 工具链，不下载依赖。需要 Swift 编译器和包括 `NSPasteboard.accessBehavior` 的 macOS SDK（15.4 起）。最低部署目标是 macOS 14，未逐个验证所有系统版本。

```sh
uname -m
xcrun swiftc --version
xcrun --sdk macosx --show-sdk-version
./build.sh all
```

| 命令 | 结果 |
| --- | --- |
| `./build.sh` 或 `./build.sh app` | 编译并生成 `dist/超级剪贴板.app`，加入图标和 MIT 许可证，再做本地临时签名与校验 |
| `./build.sh test` | 在 `.build/` 编译并运行隔离检查，生成 `.build/checks/` 下的示例视图 |
| `./build.sh all` | 先测试，通过后再构建应用 |

1.3 在 Apple Swift 6.4.2、macOS SDK 27.2 下构建，脚本使用 Swift 5 语言模式。编译完成后请把应用移到固定位置再运行。本地临时签名没有经过 Apple 开发者签名和公证流程。换用新构建前，请先处理好临时队列和仅本次运行的历史，再退出原应用。避免同时运行两个版本争用快捷键。权限失效时参考[换贴排查](troubleshooting.md)。

## 检查的范围

`CLIP_TEST` 构建向应用传入独立的测试剪贴板和随机命名的设置域。存储测试使用临时目录和测试密钥。测试不安装全局按键监听，不对其他应用发送粘贴，也不读取系统通用剪贴板。面板和示例图由本进程的 AppKit 视图离屏渲染。

| 文件 | 检查的行为 |
| --- | --- |
| [Checks.swift](../Tests/Checks.swift) | 首次启动、暂停、隐私过滤、历史与队列、加密存取、独立进程读取测试文件引用 |
| [QuickChecks.swift](../Tests/QuickChecks.swift) | ⌘V 正常放行、5 秒窗口、列表选择与取消、首行预览和下次粘贴 |
| [ComposerChecks.swift](../Tests/ComposerChecks.swift) | 模拟网页编辑器、迟到的光标和选区、文本标记、焦点变化、仅复制及中止条件 |
| [NativeFields.swift](../Tests/NativeFields.swift) | 隐藏窗口中的文本框、搜索框、组合框、多行编辑器及密码框识别。前四种控件各检查空白和带选区的文本，包含 Emoji |

1.3 的测试输出为 `PASS 503 checks`。部分系统在测试进程回读自己写入的文件引用时会输出 `sandbox_extension_consume` 提示。测试还会启动独立读取进程，核对文件、目录和原始字节。请同时检查进程退出码、`Peer file consumer` 和最终结果。测试失败时脚本返回非零状态。

这些检查不覆盖真实设备授权、全局键盘事件传递和每个第三方应用的编辑器。网页和客户端兼容性请分别记录应用版本、输入框类型和实际结果。

## 手动复核

使用新建的本地空白文稿，避免在按回车会发布内容的界面做首轮测试。

1. 开始记录并启用换贴。先复制两行文字，再复制一段不同的单行文字。按 ⌘V 后原样出现单行文字。松开 Command，按 ↓，确认上一条只显示首行。
2. 按 Esc，检查单行文字还在。再次粘贴，出现列表后选中两行文字并回车，检查仅刚粘贴的一段被替换。下一次 ⌘V 应该出现完整两行文字。
3. 在一段文字中选中几个字后粘贴。确认换贴保留选区前后内容。再试一次，粘贴后先移动光标，确认原来的替换操作失效。
4. 暂停记录，复制一个新的虚构短语。恢复记录后确认它没有被补录。检查顺序队列取出一条后，历史中仍然保留这一条。

## 代码入口

- [main.swift](../Sources/main.swift) 和 [App.swift](../Sources/App.swift) 负责正常运行与测试入口、生命周期和偏好。
- [Clipboard.swift](../Sources/Clipboard.swift)、[Library.swift](../Sources/Library.swift) 和 [Vault.swift](../Sources/Vault.swift) 负责捕获、过滤、队列和可选本机存储。
- [QuickKeys.swift](../Sources/QuickKeys.swift) 与 [QuickPaste.swift](../Sources/QuickPaste.swift) 识别快捷键，管理等待、选择和确认。
- [InputSupport.swift](../Sources/InputSupport.swift)、[QuickAX.swift](../Sources/QuickAX.swift) 与 [Composer.swift](../Sources/Composer.swift) 判断能否编辑、读取范围并核对选区。
- [QuickController.swift](../Sources/QuickController.swift) 协调候选框、授权和结果提示。[Artwork.swift](../Sources/Artwork.swift) 与 [MakeIcon.swift](../Tools/MakeIcon.swift) 生成应用图标。

## Build notes in English

Run `./build.sh all` in a native arm64 terminal on a Mac with a logged-in desktop. It compiles and runs the isolated checks before building a locally ad hoc signed app. The tests use named test pasteboards, a temporary settings domain, disposable storage and offscreen AppKit controls. They do not exercise a live global keyboard tap or prove compatibility with every third-party editor. Test those separately in a blank document with synthetic text.
