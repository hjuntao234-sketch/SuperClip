<p align="center">
  <img src="docs/images/icon.png" width="88" height="88" alt="">
</p>
<h1 align="center">超级剪贴板 · SuperClip</h1>
<p align="center">
  <strong>先按 ⌘V。想换上一条？松开 Command，按 ↓，再按回车。</strong>
</p>
<p align="center">
  macOS 菜单栏工具 · Swift / AppKit · Apple 芯片 · MIT<br>
  <a href="docs/guide.md">使用指南</a> · <a href="docs/troubleshooting.md">换贴排查</a> · <a href="docs/development.md">构建与测试</a> · <a href="README.en.md">English</a>
</p>

你先复制了题干，又复制了解析。回到讲义里按下 **⌘V**，才发现这里该放题干。

松开 Command，在 **5 秒内按 ↓**。用 ↑ ↓ 浏览之前复制的文字，按回车换掉刚粘贴的解析。列表只显示首行，确认时会换入整段纯文字。**下次按 ⌘V 还是题干**，直到你复制或取用别的内容。

<p align="center">
  <img src="docs/images/choose.png" width="48%" alt="在练习页按向下键，选中首行为「画出函数的图像。」的记录">
  <img src="docs/images/replaced.png" width="48%" alt="确认后整段两行文字已替换，下一次粘贴也会用它">
</p>

图中是内置练习，使用示例文字。按 **Esc** 可取消选择，保留原来的粘贴结果。

## 在 Mac 上试用

1.3 提供源码。构建脚本面向 **Apple 芯片 Mac**，最低部署目标为 macOS 14。需要含 Swift 编译器和 macOS 15.4 或更新 SDK 的 Xcode 或命令行工具。未安装开发工具时，可先运行 `xcode-select --install`。

```sh
git clone https://github.com/hjuntao234-sketch/SuperClip.git
cd SuperClip
./build.sh
open dist
```

1. 把生成的 **超级剪贴板.app** 拖到「应用程序」，从那里打开。脚本只做本地临时签名，不自动安装、启动或添加登录项。
2. 先点「试用示例」看看效果。准备记录时，选好保留方式，点「开始记录」。默认仅本次运行有效。
3. 想在其他应用里用 ↓ 换贴，右键菜单栏图标，选「粘贴后按 ↓ 换一条…」，按练习页提示开启辅助功能。只想手动找回历史，可以跳过这一步。
4. 启动后分别复制「苹果」和「橘子」。在空白文稿里按 ⌘V，看到「橘子」后松开 Command，5 秒内按 ↓。看到候选里的「苹果」再按回车。

> **看清候选框底部的提示。** 输入框提供足够信息时，SuperClip 会核对原文和选区再替换。提示「仅复制」时，回车只会更新剪贴板，需要自己选中原文再粘贴。聊天、评论或搜索框里没出现列表时，别按回车试探，原应用可能直接发送或提交。[按 ↓ 没反应时怎么查？](docs/troubleshooting.md)

## 还有两种用法

| 要做的事 | 默认操作 |
| --- | --- |
| 找回一张图、一组文件或几天前的文字 | 按 **⌃⌥V** 打开历史，搜正文、文件名、备注或来源。选好后按回车复制，再到目标位置按 ⌘V。 |
| 依次填入题干、提示、解析 | 点「开始连拷」，分三次 ⌘C。到每个位置按 **⌃⌥N** 取下一条，再按 ⌘V。也可以把待取文字按行合并。 |

<p align="center">
  <img src="docs/images/history.png" width="80%" alt="示例历史可搜索文字、图片和文件，并在右侧预览">
</p>

## 复制敏感信息前，请先暂停记录

右键菜单栏图标即可暂停。在历史面板内也可按 **⌘R**。恢复后从下一次复制开始。

- 应用在本机处理历史，无需账户，没有内置云同步或遥测。系统剪贴板及其他应用仍有各自的数据处理方式。
- 可选「本机保留 7 天」。历史用 AES-GCM 加密，密钥放在本机钥匙串。收藏保留到移除，顺序队列退出即清空。
- 文件只记录原路径。隐私过滤会跳过部分敏感格式和来源，无法识别所有秘密。不要在公开反馈中粘贴真实历史、密钥或个人资料。

[查看保留、清理和登录设置](docs/guide.md) · [查看测试覆盖范围](docs/development.md) · [MIT 许可证](LICENSE)
