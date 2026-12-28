<p align="center">
  <img src="Resources/FlickHalo.svg" width="108" alt="FlickHalo">
</p>

<h1 align="center">FlickHalo</h1>
<p align="center"><b>Touch keyboard, one-finger radial shortcuts, and offline dictation built for macOS tablets.</b></p>
<p align="center">
  <a href="https://github.com/Gurara-nya/FlickHalo/releases/latest"><b>Download v1.3.0 (arm64)</b></a> ·
  <a href="https://github.com/Gurara-nya/FlickHalo/releases/download/v1.0.0/FlickHalo-WheelDemo.mp4">9s Gesture Demo</a> ·
  <a href="docs/keyboard.zh-CN.md">Keyboard Guide (ZH)</a> ·
  <a href="README.md">简体中文</a>
</p>

Type with both thumbs while holding a tablet. For reading and selecting text, turn off auto-show in the menu bar and double-tap the floating orb when you want to type. FlickHalo runs after login and combines an offline Chinese/English keyboard, radial shortcuts and dictation drafts in a native Swift/AppKit app. It installs no drivers.

![Landscape split keyboard with Pinyin candidates, two spacebars and an open center](docs/images/SplitKeyboard.png)

## New in v1.3.0

- **Split keyboard.** Enable 横屏分体键盘 in Settings → Keyboard. Tap through the center to reach the document. Portrait, narrow screens and floating mode keep the full layout.
- **Less drawing during Pinyin input.** Reusing the key background reduced median offscreen draw time from **43.76 ms to 3.92 ms** across three runs on the same device. [Method and results](docs/keyboard-verification.md) cover drawing only. End-to-end typing latency also depends on the target app.
- **OnePlus Pad 2 Pro.** Idle touch polling now reads one driver property per tick instead of four. Keyboard cover detection uses the driver's in-use state when available. Logitech M585/M590 mouse shortcuts no longer count as a keyboard.
- **OPPO Pad Mini.** An optional GT9966 tap detector is off by default. Tests use simulated reports. [Device feedback](docs/tablets.md) is welcome.

<p align="center">
  <img src="docs/images/Wheel.png" width="45%" alt="FlickHalo two-ring radial menu with Copy highlighted">
  <img src="docs/images/Preview.png" width="47%" alt="Dictation draft and touch editing strip">
</p>

---

## Touch Keyboard Built for Fingers

Tap a recognized text field to show the keyboard. You can also double-tap the orb or use the radial wheel or menu bar.

![FlickHalo Offline Pinyin Touch Keyboard](docs/images/KeyboardPinyin.png)

- **Offline Simplified Chinese Pinyin & English**: Embedded arm64 `librime` engine and dictionary with swipeable candidates and resettable local frequency learning.
- **Key Flicks**: Short downward flick on letter keys outputs secondary digits and punctuation directly.
- **6-Category Symbol, Emoji & Control Drawer**: Quick access to Common, **auto-paired brackets** (automatically moves the cursor inside `()`, `[]`, `{}`, `""`, `「」`), Math, Code, Emoji, and Control keys.
- **2D Spacebar Cursor Scrub & Floating Positioning**: Hold Space (~0.34s) and glide in 2D to position the cursor; drag the top handle freely anywhere on screen (downward pull only dismisses when starting near the bottom edge).
- **Secure Direct Input & 1-Tap System Keyboard Toggle**: Standard app password fields support direct ASCII keycode entry (toggleable in Settings → Keyboard). For kernel-protected `SecurityAgent` prompts, login, or lock screen, flip Apple's System Accessibility Keyboard on/off with one tap from the menu bar, keyboard toolbar, symbol drawer, keystrip, or orb wheel.

See [Chinese Keyboard Guide](docs/keyboard.zh-CN.md) and [v1.3.0 Verification Notes](docs/keyboard-verification.md).

---

## One-Finger Two-Ring Radial Wheel

Press the floating orb and swipe toward a sector—distance selects inner vs. outer ring, overshoot still hits the command, and sliding back to center or beyond the outer limit cancels cleanly.

- **Default inner ring** includes **Copy, Cut, Redo, Touch Keyboard, Paste, Return, Undo, and Select All** so copy → paste → Enter takes three effortless flicks.
- **23 built-in commands** including `Return`, `Shift+Return`, `Tab`, `Space`, `Backspace`, `Forward Delete`, `Escape`, `System Keyboard`, `Mission Control`, and `Screenshot`.
- **Fully customizable**: Bind any of the 16 slots or the double-tap gesture to built-in commands, any `.app` (drag-and-drop supported), **standalone special keys** (without requiring modifiers), or full keyboard shortcuts. Tune inner/outer radii, button diameters, crossover distance, and double-tap delay.

[Watch Tuning Demo](https://github.com/Gurara-nya/FlickHalo/releases/download/v1.0.0/FlickHalo-TuningDemo.mp4) · [Wheel Sizing](docs/images/WheelSizing.png) · [Double-Tap Settings](docs/images/DoubleTap.png)

---

## Dictation, Clause Editing & Optional AI

- **Draft-first workflow**: Dictate into a draft, retake/reorder/delete individual clauses, correct domain terms with a local glossary, and inject only when ready.
- **On-device first**: On macOS 26+, FlickHalo prefers installed on-device `SpeechTranscriber` models before falling back to Apple dictation.
- **Optional AI**: Bring your own OpenAI, DeepSeek, SiliconFlow, Groq, or compatible endpoint for voice rewriting and Ask AI (auto-polish is off by default).

---

## Installation & Device Support

1. Download `FlickHalo-1.3.0-macOS-arm64.zip` from [Releases](https://github.com/Gurara-nya/FlickHalo/releases/latest), verify the SHA-256 checksum, unzip, and move `FlickHalo.app` to `/Applications`.
2. Open the waveform menu bar icon → **Settings (设置) → Permissions (权限)** and enable **Accessibility** (plus **Microphone** for dictation).
3. Enable **Launch at Login (登录时自动启动)** in Settings or the menu bar if you want FlickHalo ready after every login.

The app targets **macOS 15+ on arm64**. The ZIP contains an ad-hoc signed app without Apple notarization. Version 1.3.0 passed all **212 automated checks** and a split-window test on a **OnePlus Pad 2 Pro running macOS 27.3.1**. Direct finger input on the new layout still needs device testing. [Report a device test](https://github.com/Gurara-nya/FlickHalo/issues/new?template=tablet.yml).

*The app interface is in Simplified Chinese.*

## Privacy

Keyboard, wheel shortcuts, window tiling, and macOS 26+ on-device transcription require no API keys and stay completely local. Optional cloud ASR and AI providers receive only the audio/text you explicitly send. Credentials entered in Settings are stored in `~/Library/Application Support/FlickHalo/credentials.json` (`0600`), and environment variables are supported.

## Build & Verify

Requires **Swift 6** and the **macOS 26 SDK** or later (no third-party Swift packages or Homebrew required).

```bash
git clone https://github.com/Gurara-nya/FlickHalo.git
cd FlickHalo
swift run -c release FlickHaloVerify
./scripts/build_app.sh release
open dist/FlickHalo.app
```

The verification suite uses isolated preferences and mock inputs—never touching your microphone or paid APIs. Run `./scripts/verify_keyboard_ui.sh` from a logged-in desktop to check split window behavior and measure drawing time.

## License

Released under the [GNU GPL v3.0](LICENSE) · Copyright © 2026 Gurara-nya
