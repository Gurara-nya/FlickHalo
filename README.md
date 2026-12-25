<p align="center">
  <img src="Resources/FlickHalo.svg" width="108" alt="FlickHalo">
</p>

<h1 align="center">FlickHalo · 轻环</h1>
<p align="center">在 macOS 平板上，一根手指就能复制、粘贴、听写和切换应用。</p>
<p align="center">
  <a href="https://github.com/Gurara-nya/FlickHalo/releases/latest"><b>下载 Mac 版</b></a> ·
  <a href="https://github.com/Gurara-nya/FlickHalo/releases/download/v1.0.0/FlickHalo-WheelDemo.mp4">9 秒手势演示</a> ·
  <a href="docs/guide.zh-CN.md">使用手册</a> ·
  <a href="README.en.md">English</a>
</p>

把平板刷入 macOS 后，选好一段文字，手边却没有键盘。用轻环，按住悬浮球直接上滑，看到球心显示「复制」就松手。点进目标输入框，再向下滑到「粘贴」。手指越过图标也能选中，不必反复瞄准小按钮。

<p align="center">
  <img src="docs/images/Wheel.png" width="45%" alt="双圈轮盘，内圈上滑选中复制">
  <img src="docs/images/Preview.png" width="47%" alt="听写草稿与触控编辑栏">
</p>

## 触控键盘

点输入框呼出键盘，输入 nihao 后点“你好”。横滑浏览候选，长按空格移动光标，下滑把手收起。连接实体键盘时默认暂停自动弹出，双击悬浮球仍可手动呼出。

[安装、手势与权限](docs/keyboard.zh-CN.md) · [验证范围](docs/keyboard-verification.md)

![轻环离线拼音](docs/images/KeyboardPinyin.png)

## 三个手势开始用

| 手势 | 默认操作 |
| --- | --- |
| 轻点、双击 | 轻点开始听写，已有草稿时继续补说。双击打开触控键盘。 |
| 按下就滑 | 方向决定指令，距离决定内外圈。松手执行，滑回球心或滑得太远就取消。 |
| 长按再拖 | 等约 0.5 秒出现四向箭头后，拖到屏幕任意位置。重启后保留位置。 |

在「设置 → 悬浮窗」里，可以把 **16 个位置**换成常用指令、任意 Mac 应用或组合键。比如同样向右滑，短滑重做，长滑打开 Safari。轮盘半径、按钮大小、切换距离和双击间隔都能调。想让单击立即开始听写，可以关闭双击。

[查看轮盘调节演示](https://github.com/Gurara-nya/FlickHalo/releases/download/v1.0.0/FlickHalo-TuningDemo.mp4) · [查看双击设置](docs/images/DoubleTap.png)

## 安装

1. 从 [Releases](https://github.com/Gurara-nya/FlickHalo/releases/latest) 下载 arm64 压缩包，解压后将 `FlickHalo.app` 拖入「应用程序」。
2. 打开应用，在菜单栏的波形图标中选择「设置 → 权限」。如果暂时看不到悬浮球，可以点「重置悬浮窗位置」。
3. 给需要的功能授权。复制、粘贴、模拟按键和窗口控制需要辅助功能权限。听写需要麦克风，使用系统听写时还可能需要语音识别权限。

首发包面向 **macOS 15 及以上的 arm64 设备**，采用本地临时签名，未经 Apple 公证。若系统拦截，请先核对发布页校验值和来源，或按下方步骤自行编译。不要关闭系统安全保护。

## 在运行 macOS 的平板上

轻环是独立的桌面工具，适合 [UniXNU](https://github.com/UniXNU/UniXNU) 等移植项目的用户，也可以在 Mac 上配合外接触摸屏使用。它在登录后运行，不安装驱动，不修改引导或系统卷，不能用于登录界面或锁屏解锁。触控键盘支持离线简体全拼、英文、数字和两页符号。原来的工具面板现在叫「快捷键」。

**验证范围**为 Apple Silicon Mac、模拟触控事件和公开语音样本，尚未在移植平板上实测。触摸驱动需要能连续发送按下、拖动和松开事件。麦克风驱动和本机语音模型的可用性也取决于具体设备。

欢迎按照 [平板试用清单](docs/tablets.md) 在自己的机型上试用，或[提交兼容性反馈](https://github.com/Gurara-nya/FlickHalo/issues/new?template=tablet.yml)。反馈时请勿上传密钥或私人听写内容。

## 输入、改稿与隐私

- 听写先进入草稿。可单句重说、手动编辑或用专名词典纠正误写，确认后再输入目标应用。标有「自动回车」的短语和「上屏并回车」会额外发送回车。
- 轮盘、窗口操作和 Apple 听写无需 API 密钥。在 macOS 26 及以上系统，优先使用当前语言已安装的本机模型。模型不可用时，系统听写可能使用网络。
- 只有选用云端转写、AI 问答或改稿等功能时，才需要配置相应服务。录音、草稿、选中文字、词典或提问内容可能发送给所选服务。自动润色默认关闭。
- 在设置中输入的密钥以**明文**保存在当前用户的 `~/Library/Application Support/FlickHalo/credentials.json`，文件权限为 `0600`。也可以使用环境变量。请勿共享此文件。[权限、数据和服务说明](docs/guide.zh-CN.md#权限和语音服务)

## 从源码构建

使用 Swift 6 和 macOS 26 或更新的 SDK。项目使用系统框架，不需要安装第三方 Swift 包。

```bash
git clone https://github.com/Gurara-nya/FlickHalo.git
cd FlickHalo
swift run -c release FlickHaloVerify
./scripts/build_app.sh release
open dist/FlickHalo.app
```

验证程序使用独立偏好设置和模拟输入，不录制真实麦克风，也不调用付费 API。

## 许可证

[GNU General Public License v3.0](LICENSE) · Copyright © 2026 Gurara-nya
