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

1.4.2 在 Apple Swift 6.4.2、macOS SDK 27.2 下构建，脚本使用 Swift 5 语言模式。编译完成后请把应用移到固定位置再运行。本地临时签名没有经过 Apple 开发者签名和公证流程。换用新构建前，请先处理好临时队列和仅本次运行的历史，再退出原应用。避免同时运行两个版本争用快捷键。权限失效时参考[换贴排查](troubleshooting.md)。

## 检查的范围

`CLIP_TEST` 构建向应用传入独立的测试剪贴板和随机命名的设置域。存储测试使用临时目录和测试密钥。测试不安装全局按键监听，不对其他应用发送粘贴，也不读取系统通用剪贴板。面板和示例图由本进程的 AppKit 视图离屏渲染。

| 文件 | 检查的行为 |
| --- | --- |
| [Checks.swift](../Tests/Checks.swift) | 首次启动、暂停、隐私过滤、历史与队列、加密存取、独立进程读取测试文件引用 |
| [QuickChecks.swift](../Tests/QuickChecks.swift) | ⌘V 正常放行、5 秒窗口、列表选择与取消、首行预览和下次粘贴 |
| [ComposerChecks.swift](../Tests/ComposerChecks.swift) | 模拟网页编辑器、迟到的光标和选区、文本标记、焦点变化、仅复制及中止条件 |
| [SearchChecks.swift](../Tests/SearchChecks.swift) | 新标签页名称、网页搜索标签、动态标识、空占位提示、普通组合框和评论框的区分、单按 ↓ 与回车放行、↑ 后 ↓ 打开、单按 ↑ 归还、长按、焦点变化、超时、修饰键、搜索栏练习与下一次粘贴 |
| [NativeFields.swift](../Tests/NativeFields.swift) | 隐藏窗口中的文本框、搜索框、组合框、多行编辑器及密码框识别。前四种控件各检查空白和带选区的文本，包含 Emoji。另核对 AppKit 文本区的「问问 Google」「Search」「评论」三种名称 |

1.4.2 的测试输出为 `PASS 850 checks`。部分系统在测试进程回读自己写入的文件引用时会输出 `sandbox_extension_consume` 提示。测试还会启动独立读取进程，核对文件、目录和原始字节。请同时检查进程退出码、`Peer file consumer` 和最终结果。测试失败时脚本返回非零状态。

这些检查不覆盖真实设备授权、全局键盘事件传递和每个第三方应用的编辑器。网页和客户端兼容性请分别记录应用版本、输入框类型和实际结果。

## 手动复核

使用新建的本地空白文稿，避免在按回车会发布内容的界面做首轮测试。

1. 开始记录并启用换贴。先复制两行文字，再复制一段不同的单行文字。按 ⌘V 后原样出现单行文字。松开 Command，按 ↓，确认上一条只显示首行。
2. 按 Esc，检查单行文字还在。再次粘贴，出现列表后选中两行文字并回车，检查仅刚粘贴的一段被替换。下一次 ⌘V 应该出现完整两行文字。
3. 在一段文字中选中几个字后粘贴。确认换贴保留选区前后内容。再试一次，粘贴后先移动光标，确认原来的替换操作失效。
4. 暂停记录，复制一个新的虚构短语。恢复记录后确认它没有被补录。检查顺序队列取出一条后，历史中仍然保留这一条。
5. 在「试试搜索栏」中，先按 ⌘V 再按 ↓，确认出现的是搜索建议。重新按 ⌘V，松开 Command，快速按 ↑ 再按 ↓，确认出现剪贴板历史。单独按 ↑ 并等候片刻，应只移动建议光标。最后在不会发送消息的目标搜索栏里分别复核两条路径。

## 搜索栏的按键处理

[SearchField.swift](../Sources/SearchField.swift) 只为当前这次粘贴判断控件类型。优先看原生 [搜索栏子角色](https://developer.apple.com/documentation/applicationservices/kaxsearchfieldsubrole) 和网页搜索标记。对部分单行控件，也会检查明确的控件标识、角色说明、占位文字和网页类名。它不会按应用名称切换整款应用的按键。仅凭组合框类型或「当前页面在搜索」不足以切换。

Google 网页可以用组合框角色并保留空白占位提示。1.4.1 会在可编辑的组合框或文本区核对特定网页类名。已有信息不足时，对通过检查的文本控件再请求一次简短的辅助功能名称，按完整标签匹配。首次粘贴时，这批可选请求的超时为 12 毫秒。标签不写入设置或历史。不会用页面网址、窗口标题或搜索词判断快捷键。可参考 Chromium 对[标签和角色的映射](https://chromium.googlesource.com/chromium/src/%2B/HEAD/ui/accessibility/platform/ax_platform_node_cocoa.mm#2858)以及[应用角色查询的处理](https://chromium.googlesource.com/chromium/src/%2B/HEAD/chrome/browser/chrome_browser_application_mac.mm#394)。

Chrome 新标签页中间的「问问 Google」可显示为普通文本区。1.4.2 在已知 Chromium 浏览器内按名称或占位提示做完整匹配。该判断适用于简繁中文和英文中的部分固定文案。仅有「Google」字样、普通组合框角色或浏览器进程都不足以触发。测试覆盖 AppKit 控件名称及进程内按键，仍需用真实键盘分别核对新标签页和 Google 网页。

[SearchArrows.swift](../Sources/SearchArrows.swift) 对应每次按下和松开。搜索栏中的第一个 ↑ 最多等待约 0.4 秒。成功配对就打开历史。未配对时，仅在原进程和同一输入框仍有焦点时归还 ↑。若另一按键先到，使用 [tapPostEvent](https://developer.apple.com/documentation/coregraphics/cgevent/tappostevent%28_%3A%29) 保持事件顺序。计时器到期时，仅向原进程 [postToPid](https://developer.apple.com/documentation/coregraphics/cgevent/posttopid%28_%3A%29)。测试会把归还动作送进进程内的测试记录器，禁止把测试按键送到任何真实应用。

## 代码入口

- [main.swift](../Sources/main.swift) 和 [App.swift](../Sources/App.swift) 负责正常运行与测试入口、生命周期和偏好。
- [Clipboard.swift](../Sources/Clipboard.swift)、[Library.swift](../Sources/Library.swift) 和 [Vault.swift](../Sources/Vault.swift) 负责捕获、过滤、队列和可选本机存储。
- [QuickKeys.swift](../Sources/QuickKeys.swift) 与 [QuickPaste.swift](../Sources/QuickPaste.swift) 识别快捷键，管理等待、选择和确认。
- [InputSupport.swift](../Sources/InputSupport.swift)、[QuickAX.swift](../Sources/QuickAX.swift) 与 [Composer.swift](../Sources/Composer.swift) 判断能否编辑、读取范围并核对选区。
- [QuickController.swift](../Sources/QuickController.swift) 协调候选框、授权和结果提示。[Artwork.swift](../Sources/Artwork.swift) 与 [MakeIcon.swift](../Tools/MakeIcon.swift) 生成应用图标。

## Build notes in English

Run `./build.sh all` in a native arm64 terminal on a Mac with a logged-in desktop. It compiles and runs the isolated checks before building a locally ad hoc signed app. The tests use named test pasteboards, a temporary settings domain, disposable storage and offscreen AppKit controls. They do not exercise a live global keyboard tap or prove compatibility with every third-party editor. Test those separately in a blank document with synthetic text.
