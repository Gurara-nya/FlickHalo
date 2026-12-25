# 轻环 1.2.0 验证记录

本次验证覆盖 Apple 芯片 Mac（macOS 27.3）以及一加平板 2 Pro（arm64 移植版 macOS 27.3，配备 `ErhaiTouchHID` 原生触摸屏）实机。应用和内嵌 librime 均为 arm64，在打包后和 ZIP 解压后均通过 `codesign --verify --deep --strict` 校验。动态库只引用系统库，未做 Apple 公证。

| 项目 | 结果 |
| --- | --- |
| 发布配置自动验证 | `FlickHaloVerify` 193 项全部通过。覆盖旧配置迁移、点击与通知乱序、手动收起与去抖、切目标取消、HID 分类、单指/多指按键与轮盘跟踪、Key Flicks、6 分类符号抽屉、二维光标滑移、安全输入开关、轮盘默认回车与单特殊键、开机自启配置及无权限剪贴板保护等。 |
| 实机触控与防卡键 | 在一加平板 2 Pro（`ErhaiTouchHID`）实测原生触控点击输入框自动弹出键盘、隔离会话事件发送快捷键不卡 ⌘ 修饰键、键盘向下自由拖动定位且仅底边下滑才收起、单指双击与轮盘快速滑选不串扰。 |
| 符号、安全直输与系统键盘切换 | 实测字母键短下滑副符号、成对括号自动移光标、6 分类符号/Emoji/控制抽屉、普通应用密码框安全直输（含全部可打印 ASCII 字符键码映射）以及菜单栏/工具栏/轮盘一键切换系统辅助功能键盘。 |
| 内置全拼 | nihao、zhongguo、beijing、womenjintianqugongyuan 分别选到“你好”“中国”“北京”“我们今天去公园”。另测改错、后续候选、快速混输与清除词频。 |
| 动画与签名 | 连续反转收起后面板不可见且不接收点击；`dist/FlickHalo.app` 与发布 ZIP 解压产物均通过严格深度签名校验。 |

可在项目根目录运行以下命令复核。构建使用仓库中的 arm64 库和预编译词典，无需 Homebrew。

~~~sh
swift run -c release FlickHaloVerify
./scripts/build_app.sh release
codesign --verify --deep --strict --verbose=2 dist/FlickHalo.app
open dist/FlickHalo.app
~~~
