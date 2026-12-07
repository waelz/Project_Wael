# Mouse Jiggler (macOS)

Menu bar app that keeps your Mac awake and your status "active".

## Build

```bash
./build.sh            # → build/Mouse Jiggler.app
./build.sh --install  # also copies it to /Applications
```

Only needs the Xcode Command Line Tools (`xcode-select --install`). Requires macOS 13 or later.

## Usage

- **Left-click** the cursor icon in the menu bar to start or pause.
- **Right-click** opens the menu: interval (10s–5min), Jiggle Now, Only When Idle, Prevent Display Sleep, Start at Launch, Quit.
- Allow **Accessibility** access on first launch (System Settings → Privacy & Security → Accessibility). Without it the cursor can't be moved, but "Prevent Display Sleep" still works.

## How it works

- Every interval it posts a real HID mouse-move event, 1px over and back. This resets the system idle timer, so Teams and Slack keep showing you as active.
- With **Only When Idle** on, it only jiggles when you haven't touched the mouse or keyboard during that interval.
- **Prevent Display Sleep** holds an `IOPMAssertion`, the same mechanism `caffeinate -d` uses.
