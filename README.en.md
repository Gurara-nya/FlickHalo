# FlickHalo

**One-finger shortcuts, dictation and a compact keyboard for macOS tablets.**

[Download for arm64](https://github.com/Gurara-nya/FlickHalo/releases/latest) · [Watch the gesture demo](https://github.com/Gurara-nya/FlickHalo/releases/download/v1.0.0/FlickHalo-WheelDemo.mp4) · [简体中文](README.md)

<img src="docs/images/Wheel.png" width="408" alt="FlickHalo radial menu with Copy highlighted">

Select text, swipe up from the floating button and release to copy. Place the cursor in another app and swipe down to paste. The direction selects a command and the distance selects a ring. You can overshoot an icon, change direction or return to the center to cancel.

- **Tap** to dictate into a draft. Tap twice for the compact keyboard. You can disable the double-tap delay.
- **Hold** for half a second to reposition the button. The wheel folds inward at screen edges.
- **Customize** either ring with apps, keyboard shortcuts or editing commands. Each of the 16 slots, ring sizes, crossover distance and double-tap action can be adjusted.
- **Edit** one sentence at a time, dictate a replacement or use an optional AI provider. The current interface is in Simplified Chinese.

## Touch keyboard

Version 1.1 adds offline Simplified Chinese Pinyin, English, symbols, swipeable candidates and a draggable floating layout. The keyboard can open on a deliberate click in an editable field. Connecting a hardware keyboard pauses automatic display by default. See the [Chinese guide](docs/keyboard.zh-CN.md) and [test notes](docs/keyboard-verification.md).

## Installation and device support

The release targets arm64 and macOS 15 or later. Unzip the app and move it to Applications. The binary is ad-hoc signed and has not been notarized by Apple. Verify the release checksum or build it yourself. Use the waveform menu to reach Settings (设置) and Permissions (权限).

FlickHalo runs after login. It complements touchscreen projects such as [UniXNU](https://github.com/UniXNU/UniXNU) and Macs with external touch displays. It requires working pointer events, including press, drag and release. It does not install drivers or supply a lock-screen keyboard. The release was tested on an Apple Silicon Mac with simulated touch events. **Tablet ports have not been verified.** [Report a device test](https://github.com/Gurara-nya/FlickHalo/issues/new?template=tablet.yml).

## Privacy

Accessibility permission enables key events, pasting and window management. Dictation requires a microphone. On macOS 26 or later, FlickHalo prefers an installed on-device transcription model. The system fallback can require speech recognition permission and a network connection. Shortcuts and Apple dictation need no API key.

Optional cloud transcription and AI tools send applicable audio, text and context to the selected provider. Keys entered in Settings are stored as plaintext in `~/Library/Application Support/FlickHalo/credentials.json` with mode `0600`. Environment variables are supported. Keep credentials, private dictation and clipboard contents out of reports.

## Build and verify

Use Swift 6 with the macOS 26 SDK or later, on a Mac. No third-party Swift packages are required.

```bash
swift run -c release FlickHaloVerify
./scripts/build_app.sh release
open dist/FlickHalo.app
```

The verification suite uses mock input and isolated preferences. It does not record audio or call paid APIs.

Released under the [GNU GPL v3.0](LICENSE).
