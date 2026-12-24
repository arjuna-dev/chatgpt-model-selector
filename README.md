# ChatGPT Model Selector

A compact native macOS companion for the official ChatGPT/Codex desktop app. Drag across five configurable model and reasoning presets; release to apply the selection to the active conversation. Click the gear to choose models and reasoning levels and edit intelligence scores and estimated costs. Model choices come from `~/.codex/models_cache.json`, which Codex maintains. Open Codex to refresh the local list. A previously saved model remains visible if it is absent from the cache; availability in the desktop picker can differ.

## Build and run

Requires macOS 14 or later and Swift/Xcode Command Line Tools.

```sh
./build.sh
open build/ModelSlider.app
```

The build requires a code-signing identity named `ModelSlider Local Code Signing` in your login keychain. You may instead set `MODEL_SLIDER_SIGNING_IDENTITY` to the name of an existing valid code-signing identity. Keep the same identity between builds: macOS associates Accessibility access with the app's signing identity.

Grant the built `build/ModelSlider.app` Accessibility access in System Settings > Privacy & Security > Accessibility. Open ChatGPT with its model picker visible. If an older ModelSlider entry is enabled but access is still denied, remove that entry and add the built app again. After switching from an ad-hoc signature to a certificate, this one-time reauthorization is necessary.

The utility uses Accessibility controls in ChatGPT and verifies the selected model and effort from the composer. It does not require API credentials or patch the official app.

## Updating and checking a build

1. Run `./reload.sh`. It rebuilds with the existing signing identity, stops running copies, checks Accessibility from the signed app, and opens the exact build from this project. Keep only one launchable copy so macOS opens the intended bundle.
2. Check its signing identity with `codesign -dr - build/ModelSlider.app`. The certificate and bundle identifier must match the previously authorized build. Do not replace the certificate between updates.
3. In System Settings > Privacy & Security > Device Control and Data Access (called Accessibility on some macOS versions), check that the entry for this app is enabled. If the app reports that access is missing, remove the stale entry and add this exact app bundle again.
4. Test a real change with a ChatGPT conversation and its model picker visible. Confirm both model and reasoning effort in ChatGPT itself, and check that the operation finishes promptly. A successful build, enabled permission switch, or slider label alone does not prove the selection worked.

## Selection regression check

With a conversation open in ChatGPT, select each preset using the slider. Check the model and reasoning level shown in the ChatGPT composer after each release. Include switches from Astra High back to Terra Low and from Sol Low to Sol Medium. Also open ChatGPT's Select model submenu before choosing a different slider preset. The selector should use the open card and finish without cycling through other models.

The picker controls are found within the open card. If a future ChatGPT update changes that card, check the visible controls and update the selector before claiming the presets work. A slider label alone does not confirm the change.
