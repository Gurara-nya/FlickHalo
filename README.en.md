<p align="center">
  <img src="Resources/FlickHalo.svg" width="108" alt="FlickHalo">
</p>

<h1 align="center">FlickHalo</h1>
<p align="center"><b>Touch keyboard, one-finger radial shortcuts, and offline dictation built for macOS tablets.</b></p>
<p align="center">
  <a href="https://github.com/Gurara-nya/FlickHalo/releases/latest"><b>Download v1.2.0 (arm64)</b></a> ·
  <a href="https://github.com/Gurara-nya/FlickHalo/releases/download/v1.0.0/FlickHalo-WheelDemo.mp4">9s Gesture Demo</a> ·
  <a href="docs/keyboard.zh-CN.md">Keyboard Guide (ZH)</a> ·
  <a href="README.md">简体中文</a>
</p>

Using macOS on a tablet (such as [UniXNU](https://github.com/UniXNU/UniXNU) / OnePlus Pad 2 Pro ports) or an external touchscreen without a hardware keyboard turns everyday actions—copying, pasting, pressing Return, typing Chinese/code symbols, moving the cursor, or switching to Apple's password keyboard—into constant friction.

**FlickHalo** combines an **offline Chinese/English touch keyboard**, a **16-slot two-ring radial wheel**, and **on-device dictation with clause editing** in one lightweight, native Swift/AppKit app—zero third-party Swift packages, zero drivers, and zero system volume modifications.

<p align="center">
  <img src="docs/images/Wheel.png" width="45%" alt="FlickHalo two-ring radial menu with Copy highlighted">
  <img src="docs/images/Preview.png" width="47%" alt="Dictation draft and touch editing strip">
</p>

---

## Why FlickHalo?

| Everyday Friction | Built-in / Generic Workarounds | FlickHalo v1.2.0 |
| --- | --- | --- |
| **Touch typing & Pinyin** | Large Accessibility Keyboard, slow Chinese selection, tedious symbol switching | Bundled offline **librime Pinyin** + **iPadOS-style Key Flicks** + **6-category symbol/emoji/control drawer** |
| **Auto-popup on tablets** | Fails to open on native touchscreens or flickers repeatedly | Tuned for native tablet HID touch (`ErhaiTouchHID`) & AX focus across editors; free floating drag + auto-pause with hardware keyboards |
| **Copy → Paste → Send** | Repeatedly opening menus or switching keyboards | **One-finger radial wheel**: swipe up to Copy, down to Paste, down-left for **Return** — 16 customizable slots |
| **Stuck `⌘` modifier keys** | Synthetic HID events can leave Command stuck pressed | Isolated `.privateState` + `.cgSessionEventTap` injection and proper multi-touch identity tracking |
| **Fine cursor placement** | Small-screen tap selection is error-prone | **2D spacebar cursor scrub** (left/right + up/down) and auto-cursor inside paired brackets |
| **Password & system prompts** | Silent failure in secure fields; digging through System Settings for OSK | **Secure Direct Input** (full ASCII virtual keycodes, bypassing Pinyin/clipboard) + **one-tap System Accessibility Keyboard toggle** in 5 places |
| **Always ready & private** | Cloud-only or intrusive background daemons | Built-in **Launch at Login**; keyboard, wheel, and macOS 26+ on-device dictation work **100% offline** |

---

## Touch Keyboard Built for Fingers

Automatically appears when you tap an editable text field, or toggle it anytime via double-tap on the floating orb, the radial wheel, or the menu bar.

![FlickHalo Offline Pinyin Touch Keyboard](docs/images/KeyboardPinyin.png)

- **Offline Simplified Chinese Pinyin & English**: Embedded arm64 `librime` engine and dictionary with swipeable candidates and resettable local frequency learning.
- **Key Flicks**: Short downward flick on letter keys outputs secondary digits and punctuation directly.
- **6-Category Symbol, Emoji & Control Drawer**: Quick access to Common, **auto-paired brackets** (automatically moves the cursor inside `()`, `[]`, `{}`, `""`, `「」`), Math, Code, Emoji, and Control keys.
- **2D Spacebar Cursor Scrub & Floating Positioning**: Hold Space (~0.34s) and glide in 2D to position the cursor; drag the top handle freely anywhere on screen (downward pull only dismisses when starting near the bottom edge).
- **Secure Direct Input & 1-Tap System Keyboard Toggle**: Standard app password fields support direct ASCII keycode entry (toggleable in Settings → Keyboard). For kernel-protected `SecurityAgent` prompts, login, or lock screen, flip Apple's System Accessibility Keyboard on/off with one tap from the menu bar, keyboard toolbar, symbol drawer, keystrip, or orb wheel.

See [Chinese Keyboard Guide](docs/keyboard.zh-CN.md) and [v1.2.0 Verification Notes](docs/keyboard-verification.md).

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

1. Download `FlickHalo-1.2.0-macOS-arm64.zip` from [Releases](https://github.com/Gurara-nya/FlickHalo/releases/latest), verify the SHA-256 checksum, unzip, and move `FlickHalo.app` to `/Applications`.
2. Open the waveform menu bar icon → **Settings (设置) → Permissions (权限)** and enable **Accessibility** (plus **Microphone** for dictation).
3. Enable **Launch at Login (登录时自动启动)** in Settings or the menu bar if you want FlickHalo ready after every login.

The release targets **macOS 15+ on Apple Silicon (`arm64`)** and is ad-hoc signed (not notarized by Apple). Version 1.2.0 is verified on both Apple Silicon Macs and a **OnePlus Pad 2 Pro running macOS 27.3 (`ErhaiTouchHID`)**, passing all **193 automated checks** in `FlickHaloVerify`. [Report a device test](https://github.com/Gurara-nya/FlickHalo/issues/new?template=tablet.yml).

*(Note: the current UI language is Simplified Chinese.)*

## Privacy

Keyboard, wheel shortcuts, window tiling, and macOS 26+ on-device transcription require no API keys and stay completely local. Optional cloud ASR and AI providers receive only the audio/text you explicitly send. Credentials entered in Settings are stored in `~/Library/Application Support/FlickHalo/credentials.json` (`0600`), and environment variables are supported.

## Build & Verify

Requires **Swift 6** and the **macOS 26 SDK** or later (no third-party Swift packages or Homebrew required):

```bash
git clone https://github.com/Gurara-nya/FlickHalo.git
cd FlickHalo
swift run -c release FlickHaloVerify
./scripts/build_app.sh release
open dist/FlickHalo.app
```

The verification suite uses isolated preferences and mock inputs—never touching your microphone or paid APIs.

## License

Released under the [GNU GPL v3.0](LICENSE) · Copyright © 2026 Gurara-nya
