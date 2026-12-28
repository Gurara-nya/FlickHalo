# 平板试用清单

FlickHalo（轻环）是登录后的悬浮输入工具。下面的步骤可以把触摸、焦点、输入和音频问题分开测试。无需提供 API 密钥。

## v1.3.0 的适配范围

| 设备或场景 | 参考讨论 | 本版行为和验证范围 |
| --- | --- | --- |
| 一加平板 2 Pro 横屏 | [分体键盘 PR #895](https://github.com/yzddmr6/onepluspad-2pro-macos/pull/895) | 可选分体、双空格、中间点穿。已在 2 Pro 上验证窗口命中和模拟点击，待双手实触反馈。 |
| 选字复制、共享键鼠 | [#957](https://github.com/yzddmr6/onepluspad-2pro-macos/issues/957)、[设计讨论 #958](https://github.com/yzddmr6/onepluspad-2pro-macos/issues/958)、[Deskflow #945](https://github.com/yzddmr6/onepluspad-2pro-macos/issues/945) | 用菜单栏开关暂停自动弹出。不会自动探测远端键鼠。 |
| 实体键盘、鼠标 | [#704](https://github.com/yzddmr6/onepluspad-2pro-macos/issues/704)、[M585/M590 #831](https://github.com/yzddmr6/onepluspad-2pro-macos/issues/831) | 支持手动唤起，按驱动上报的使用状态识别键盘盖。已模拟测试外设分类。 |
| OPPO Pad Mini | [轻环试用反馈 #117](https://github.com/GuangYiDing/OPPO-Pad-Mini-macOS-Release/discussions/117) | 有用户反馈手指点输入框无法自动弹出。新增 GT9966 短点按实验选项，默认关闭。已验证模拟报告，待真机测试。 |
| 其他设备 | [验证环境](keyboard-verification.md) | 本轮未在小米平板、外接触屏或 macOS 15 系统上复测。 |

## 键盘试用步骤

1. 在文本编辑里打开一个空白文稿。关闭菜单栏的「点输入框自动弹出」，点文稿选字，确认轻环保持收起。双击悬浮球手动唤起，输入 `nihao`，按空格选词。
2. 横屏开启「横屏分体键盘」，关闭「紧凑浮动」。试试左右两个空格，点中间空白处移动光标。展开符号抽屉再收起，确认中间可以再次点穿。转到竖屏应恢复整排。
3. 打开自动弹出，分别用手指和鼠标点文稿。若使用键盘盖，请分别记录吸附、拆下、蓝牙使用时的结果。
4. Pad Mini 若手动可用而手指不能自动唤起，请参照[键盘指南](keyboard.zh-CN.md)开启「Pad Mini 直触兼容（实验性）」。一次只让一套工具自动弹出。分别试短点按与滚动，记录是否出现两个键盘或滚动误弹。若看不到选项，请说明内屏驱动的产品名称。

## 轮盘和听写试用步骤

1. **先试滑动**。从悬浮球向上滑，经过「复制」后稍微多滑一点，再滑回球心松手。观察高亮是否跟随。这个动作应当取消，不应启动听写。若在手指离开球面后就收起，请记录触控驱动是否把拖动变成了点击。
2. **再试焦点**。在文本编辑中新建空白文档，输入并选中一段无隐私的测试文字。上滑复制，在文末放好光标后下滑粘贴。预期只插入一次。若单指滑动失效，可先用鼠标做同样的动作，定位是否与触控事件有关。
3. **检查边角和旋转**。长按悬浮球，出现四向箭头后拖到角落。再次打开轮盘，检查内外两圈是否均可选中。若设备支持旋转，请在横屏和竖屏各试一次，记录是否有错位。
4. **检查双击**。双击默认应打开键盘，麦克风不会启动。若两次点击被拆开，可以在「设置 → 悬浮窗 → 双击悬浮球」中延长间隔。
5. **单独测试听写**。在「设置 → 听写」查看麦克风和识别模式。试说一句普通话，核对预览与定稿。设备没有可用的输入音频时可以跳过，轮盘与触控键盘仍可单独测试。

## 反馈

[提交机型和结果](https://github.com/Gurara-nya/FlickHalo/issues/new?template=tablet.yml)。请区分「可用」「部分可用」「无法使用」和「未测试」。附上触摸驱动或系统镜像版本，有助于复现。无需提交设备序列号、系统账号、录音、私人文档或完整日志。

## 相关移植项目

- [UniXNU 设备目录](https://unixnu.com/zh/devices/)
- [OPPO Pad Mini](https://github.com/GuangYiDing/OPPO-Pad-Mini-macOS-Release)
- [一加平板 2 Pro](https://github.com/yzddmr6/onepluspad-2pro-macos)
- [小米平板 8 Pro](https://github.com/lenzhang/UniXNU-xiaomipad8pro)

以上链接供了解相关设备和驱动进展。FlickHalo 独立维护，版本和设备的验证范围见上表。请将本工具的问题提交到 FlickHalo 仓库。
