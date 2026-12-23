# ChatGPT Model Selector

A compact native macOS companion for the official ChatGPT/Codex desktop app. Drag across five configurable model and reasoning presets; release to apply the selection to the active conversation. Click the gear to edit model names, reasoning levels, intelligence scores, and estimated costs.

## Build and run

Requires macOS 14 or later and Swift/Xcode Command Line Tools.

```sh
./build.sh
open build/ModelSlider.app
```

Grant ModelSlider Accessibility access in System Settings > Privacy & Security. Open ChatGPT with its model picker visible. Local ad-hoc signing can require granting permission again after rebuilding or moving the app. If the existing permission does not work, quit ModelSlider, remove its old permission entry, and add the new app bundle.

The utility uses Accessibility controls in ChatGPT and verifies the selected model and effort from the composer. It does not require API credentials or patch the official app.
