<p align="center">
  <img src="Resources/FlickHalo.svg" width="108" alt="FlickHalo">
</p>

<h1 align="center">FlickHalo · 轻环</h1>
<p align="center"><b>专为 macOS 平板与触摸屏打造的触控键盘、单指轮盘与离线听写助手</b></p>
<p align="center">
  <a href="https://github.com/Gurara-nya/FlickHalo/releases/latest"><b>下载 v1.3.0 (arm64)</b></a> ·
  <a href="https://github.com/Gurara-nya/FlickHalo/releases/download/v1.0.0/FlickHalo-WheelDemo.mp4">9 秒手势演示</a> ·
  <a href="docs/keyboard.zh-CN.md">触控键盘指南</a> ·
  <a href="docs/guide.zh-CN.md">完整使用手册</a> ·
  <a href="README.en.md">English</a>
</p>

双手握着平板，拇指就能打字。只想选字、复制时，关掉菜单栏的「点输入框自动弹出」，需要输入再双击悬浮球。轻环在 macOS 登录后运行，提供离线中英文键盘、单指轮盘和听写草稿，无需安装驱动。

![横屏分体键盘输入 nihao，两侧空格均可选词，中间留给文稿](docs/images/SplitKeyboard.png)

## v1.3.0 的变化

- **双手握持**　在「设置 → 键盘」打开「横屏分体键盘」。停靠时左右各有一个空格键，中间可以点到下层文稿。转到竖屏、窄屏或紧凑浮动时自动恢复整排。
- **减少重复绘制**　进入和退出拼音组词时复用键盘底图。同机三轮离屏绘制测试的中位耗时由 **43.76 ms 降至 3.92 ms**。[测试方法与范围](docs/keyboard-verification.md)中列出了每轮数据，实际按键到上屏的延迟还受目标应用影响。
- **一加平板 2 Pro**　没有触点变化时，每轮从驱动读取的计数由 4 项降为 1 项。更新键盘盖状态判断，避免把罗技 M585/M590 的快捷键接口当成实体键盘。
- **OPPO Pad Mini**　为 GT9966 内屏加入可选的短点按识别，默认关闭。已用模拟报告验证，仍需真机反馈。[如何试用与避免双键盘](docs/tablets.md)

<p align="center">
  <img src="docs/images/Wheel.png" width="45%" alt="双圈轮盘，内圈上滑选中复制">
  <img src="docs/images/Preview.png" width="47%" alt="听写草稿与触控编辑栏">
</p>

---

## 用手势打字和移动光标

点进能识别的可编辑输入框即可自动弹出，双击悬浮球、轮盘「触控键盘」或菜单栏也可随时手动切换。

![轻环离线拼音触控键盘](docs/images/KeyboardPinyin.png)

- **离线简体全拼 + 中英混输**：内嵌 arm64 `librime` 与简体拼音词典，无需联网；横滑浏览更多候选，右箭头一键展开，本地词频随时可清空。
- **iPadOS 风格 Key Flicks**：在字母键上**短下滑**直接输出右上角副符号与数字，减少切换符号页的次数。
- **6 分类符号 / Emoji / 控制抽屉**：工具栏一键展开——覆盖 **常用、成对括号（自动把光标移到括号中间）、数学、编程、Emoji、控制键**，写代码与聊日常同样顺手。
- **二维光标滑移与快捷工具栏**：长按空格约 `0.34s` 后支持**上下左右二维拖移光标**；工具栏集成撤销、重做、全选、复制、粘贴、Esc、Tab 与一键系统键盘开关。
- **自由拖动与智能防误收**：拖动顶端把手可自由上下左右摆放并按屏幕/方向记住位置；仅当键盘贴近屏幕底边且未先上拖时，向下轻滑才会收起。
- **安全直输 + 一键切换系统辅助键盘**：普通应用密码框默认启用「安全直输」（仅英文/ASCII 键码直发、不经过拼音与剪贴板，可在设置中开关）。遇到受 macOS 内核保护的 `SecurityAgent` 授权框、锁屏或登录界面时，可通过菜单栏、键盘工具栏、符号抽屉、快捷键栏或悬浮球轮盘**一键开关系统辅助功能键盘**。

详见 [触控键盘指南](docs/keyboard.zh-CN.md) · [v1.3.0 实机与自动验证记录](docs/keyboard-verification.md)

---

## 用单指轮盘复制、粘贴和回车

按住悬浮球朝想要的图标滑动，稍微滑过图标也能命中。

| 手势 | 默认行为 |
| --- | --- |
| **轻点 / 双击** | 轻点开始语音听写（已有草稿时继续补说）；双击呼出/收起触控键盘（可关闭双击以消除单击延迟）。 |
| **按下即滑** | 方向选指令、距离切内外圈，松手执行；滑回球心或超出取消距离即取消。 |
| **长按约 0.5s 再拖** | 出现四向箭头后可拖至屏幕任意位置，重启后自动记住。 |

- **默认内圈 8 槽位**：`复制`、`剪切`、`重做`、`触控键盘`、`粘贴`、**`回车`**、`撤销`、`全选`——选完文本，**上滑复制 → 下滑粘贴 → 左下回车**无缝发送或确认。
- **内置常用控制全面补齐**：提供 `回车`、`换行 (⇧↩)`、`Tab`、`空格`、`退格`、`前删`、`Esc`、`系统键盘`、`调度中心`、`截图`、`上滚/下滚` 等 **23 项内置指令**。
- **16 个槽位深度定制**：每个位置与双击动作都可自由绑定内置指令、任意 Mac `.app`（支持直接拖放）、**单特殊键**（如独立回车/Tab/前删/方向键）或**任意组合键**；轮盘内外半径、按钮尺寸、切换阈值、越界取消距离和双击间隔均可可视化微调。

[查看轮盘调节演示](https://github.com/Gurara-nya/FlickHalo/releases/download/v1.0.0/FlickHalo-TuningDemo.mp4) · [查看尺寸设置](docs/images/WheelSizing.png) · [查看双击设置](docs/images/DoubleTap.png)

---

## 语音听写、分句改稿与可选 AI

- **先入草稿再上屏**：支持单句重说、分句删除/调序、临时手动微调与专名词典同音纠错，确认无误后再输入目标应用；不会误触回车发送（仅「上屏并回车」和带「自动回车」标记的短语发送回车）。
- **离线优先**：macOS 26 及以上优先调用系统已安装的 `SpeechTranscriber` 本机模型，音频不离机；未安装本机模型时自动回退 Apple 听写。
- **按需扩展 AI 能力**：可选接入 OpenAI / DeepSeek / 硅基流动 / Groq 或兼容接口，支持语音改稿、选中文字问 AI 与自定义改稿按钮（自动润色默认关闭）。

---

## 安装与开机自启

1. 从 [GitHub Releases](https://github.com/Gurara-nya/FlickHalo/releases/latest) 下载 `FlickHalo-1.3.0-macOS-arm64.zip`，核对同页 `SHA-256` 校验值，解压后将 `FlickHalo.app` 拖入「应用程序」。
2. 打开应用，点击菜单栏波形图标 → **设置 → 权限**：
   - **辅助功能**（必需）：用于触控键盘自动弹出、向目标应用输入文字、发送快捷键和窗口控制。
   - **麦克风**（听写所需）：本机语音模型仅需此权限；使用系统在线听写时另需**语音识别**权限。
3. 如需开机常驻，可在菜单栏或 **设置 → 悬浮窗 → 登录时自动启动** 一键开启。

> [!NOTE]
> 发布包面向 **macOS 15 及以上 Apple Silicon (`arm64`) 设备**，采用本地临时签名（ad-hoc），未经 Apple 公证。更新版本后若系统未自动沿用辅助功能授权，只需在「系统设置 → 隐私与安全性 → 辅助功能」中移除旧条目并重新添加当前 `FlickHalo.app` 即可。请勿关闭系统安全保护。

---

## 设备支持与隐私边界

- **验证范围**　v1.3.0 在一加平板 2 Pro（macOS 27.3.1，`ErhaiTouchHID`）上通过 **212 项自动检查**和分体窗口测试。新布局尚需不同驱动的手指操作反馈。欢迎参考[平板试用清单](docs/tablets.md)或[提交设备兼容性反馈](https://github.com/Gurara-nya/FlickHalo/issues/new?template=tablet.yml)。
- **干净无侵入**：仅在用户登录后运行，不安装内核扩展或驱动，不修改系统卷、引导或登录界面，退出即完全释放。
- **隐私透明**：轮盘、触控键盘、窗口分屏与本机听写无需任何 API Key。仅当你主动启用云端转写或 AI 功能时，相关录音/文本才会发往你指定的服务商；密钥保存在当前用户的 `~/Library/Application Support/FlickHalo/credentials.json`（权限 `0600`），也支持通过环境变量注入。详见 [权限、数据与语音服务说明](docs/guide.zh-CN.md#权限和语音服务)。

---

## 从源码构建

需要 **Swift 6** 与 **macOS 26 及以上 SDK**（仓库自带预编译 arm64 `librime` 与简体词典，无需 Homebrew 或第三方 Swift 包）。

```bash
git clone https://github.com/Gurara-nya/FlickHalo.git
cd FlickHalo
swift run -c release FlickHaloVerify
./scripts/build_app.sh release
open dist/FlickHalo.app
```

验证套件使用独立偏好设置与模拟输入，不会访问真实麦克风，也不触发付费 API。在已登录的桌面上运行 `./scripts/verify_keyboard_ui.sh` 可复测分体窗口和离屏绘制。

## 许可证

[GNU General Public License v3.0](LICENSE) · Copyright © 2026 Gurara-nya
