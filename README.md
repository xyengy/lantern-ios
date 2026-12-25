# Lantern Lite (iOS proof)

Native iPhone companion to Lantern: eventually plays a Lantern story beat **fully offline** on the
phone using the same GGUF roleplay model, via llama.cpp. See `../IOS_SCOPE.md` for the full scope.

**Phase 0 (now)**: SwiftUI "hello" app that proves the toolchain — GitHub Actions builds it on a
free cloud Mac runner; AltStore sideloads and signs it on the phone. See `INSTALL.md`.

## Layout

- `project.yml` — XcodeGen spec (the Xcode project is generated in CI, not committed)
- `LanternLite/` — SwiftUI sources + app icon
- `.github/workflows/ios-build.yml` — macOS runner: xcodegen → xcodebuild (unsigned) → `LanternLite.ipa` artifact

## Next phases

1. Bundle llama.cpp; load `qwen35rp:q4` GGUF (copied from the PC) → "Hello" generation on-device
2. Port Lantern's prompt + `parse_turn` + `run_turn`; play the opening beat of a story offline
3. Send one action → beat 2; save story JSON in Documents
