# ChatGPT Model Selector

A compact native macOS companion for the official ChatGPT/Codex desktop app. Drag across five configurable model and reasoning presets; release to apply the selection to the active conversation. Click the gear to edit model names, reasoning levels, intelligence scores, and estimated costs.

## Build and run

Requires macOS 14 or later and Swift/Xcode Command Line Tools.

```sh
./build.sh
open build/ModelSlider.app
```

The build requires a code-signing identity named `ModelSlider Local Code Signing` in your login keychain. You may instead set `MODEL_SLIDER_SIGNING_IDENTITY` to the name of an existing valid code-signing identity. Keep the same identity between builds: macOS associates Accessibility access with the app's signing identity.

Grant the built `build/ModelSlider.app` Accessibility access in System Settings > Privacy & Security > Accessibility. Open ChatGPT with its model picker visible. If an older ModelSlider entry is enabled but access is still denied, remove that entry and add the built app again. After switching from an ad-hoc signature to a certificate, this one-time reauthorization is necessary.

The utility uses Accessibility controls in ChatGPT and verifies the selected model and effort from the composer. It does not require API credentials or patch the official app.
