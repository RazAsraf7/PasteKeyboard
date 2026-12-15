# PasteKeyboard

![PasteKeyboard screenshot](./Screenshot.png)

PasteKeyboard is a SwiftUI macOS utility that replays whatever is in your clipboard as live keyboard input. It is built for remote sessions (vCenter / VMware web consoles, VNC, RDP, virtual consoles, kiosks) where paste is blocked but you still need to enter long text or secrets accurately.

PasteKeyboard is a fork of [ArbenP/TypeClipboard](https://github.com/ArbenP/TypeClipboard), which was inspired by [jlaundry/TypeClipboard](https://github.com/jlaundry/TypeClipboard) for Windows.

## Features
- Capture clipboard contents into an editable buffer
- **Two typing modes** (remembered between launches):
  - **Unicode**: sends each character as Unicode text. Types any character (accents, emoji) and is best for normal Mac apps.
  - **Scancode (key codes)**: presses the real physical keys, holding Shift/Option as needed, based on your current keyboard layout. Use this for vCenter, VNC, RDP, VMs and consoles, which ignore Unicode text and would otherwise receive the wrong letters. Characters with no key on your layout (emoji, some accents) are skipped and listed in the status message.
- **Send tabs as spaces** (1–8 spaces): useful when the target treats Tab as auto-completion (PowerShell, ISE, some editors)
- Adjustable countdown so you can focus the target window before typing begins
- Per-character delay plus optional trailing Return key press
- Inline guidance for macOS Accessibility permission (required to synthesize keystrokes)
- Status banners, manual capture, and cancel-in-progress typing (Esc)
- Optional auto-capture of clipboard changes (off by default to avoid surprises)

## Download
Get the latest prebuilt `PasteKeyboard.app` (zipped) from this repository's **Releases** page.

The app is ad-hoc signed, not notarized. On first launch, right-click the app and choose **Open** to get past Gatekeeper.

## First Run / Permissions
PasteKeyboard needs macOS Accessibility permission to generate keystrokes:
1. Launch the app and click **Open Settings** in the banner.
2. In *Privacy & Security ▸ Accessibility*, enable PasteKeyboard.
3. Click **Restart App** to reload with the permission applied.

If permission is missing, typing is blocked and an error banner appears at the top of the window.

Every new build of the app has a new ad-hoc signature, so after updating you may need to switch PasteKeyboard off and on again in the Accessibility list (or remove it with **–** and add it again).

## Usage
- **Capture**: Click *Capture Clipboard* (⇧⌘V) to pull the current clipboard into the buffer.
- **Edit**: Review or edit text in the buffer; metrics update live. In the preview line, `⇥` marks a tab and `⏎` a new line.
- **Choose a mode**: *Unicode* for Mac apps, *Scancode* for remote consoles.
- **Type**: Click *Type Now* to send the buffer as keystrokes. Use the countdown and delay controls to match the target's latency.
- **Cancel**: Press Esc or click *Cancel Typing* while the countdown or typing is in progress.
- **Automation**: Turn on *Update buffer when the clipboard changes* only if you want automatic capture; it's off by default to avoid overwriting edits.
- **Return key**: Toggle *Press Return after typing* if your workflow expects a trailing Enter.

## Requirements
- macOS 13 or newer
- Accessibility permission enabled for PasteKeyboard

## Build From Source
Requires Swift 6.2+.

CLI build/run:
```bash
swift build
swift run PasteKeyboard
```

## Build a `.app`
```bash
./scripts/build-app-bundle.sh
```
Output: `dist/PasteKeyboard.app` (ad-hoc signed, Swift runtime embedded).

To make a zip for a release:
```bash
cd dist && ditto -c -k --keepParent PasteKeyboard.app PasteKeyboard.zip
```

For an Xcode-based build, see `GUIDE.md`.

## Tests
```bash
swift test
```
Running the tests requires full Xcode (XCTest isn't included in the Command Line Tools).

## Troubleshooting
- **Nothing types**: Accessibility permission is not granted, or the target field rejects synthetic input (some secure fields do).
- **Remote console gets wrong letters (e.g. `aaaa`)**: Switch to *Scancode* mode.
- **Shifted characters or tabs go missing in a remote console**: Increase the per-character delay.
- **Tab triggers auto-completion**: Turn on *Send tabs as spaces*.
- **Buffer changed while editing**: Leave auto-capture off, or recapture manually.
- **Blocked at launch**: Right-click the app ▸ Open to get past Gatekeeper for ad-hoc builds.
- **Debugging key events**: Open `scripts/key-event-test.html` in a browser to see exactly which key events (`key`, `code`, `keyCode`) the browser receives.

## License
MIT License; see [LICENSE](LICENSE). Original work © arbenp.
