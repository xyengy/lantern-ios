# Installing Lantern Lite on your iPhone (no Mac, no $99)

**How it works**: GitHub Actions builds an unsigned `.ipa` on a free cloud Mac runner.
Your Windows PC's **AltServer** signs it with your normal Apple ID and installs it over USB/Wi-Fi
through the free **AltStore** app. Free Apple IDs expire after **7 days**; AltStore re-signs
automatically while AltServer runs on the same Wi-Fi.

## One-time: push the repo (from Windows PowerShell)

```powershell
cd C:\Users\daucu.UNKNOWNDEVICE\lantern\ios
gh auth login          # GitHub.com → HTTPS → Login with a web browser
gh repo create lantern-ios --private --source . --remote origin --push
```

- **Public repo** = unlimited free macOS build minutes.
- **Private repo** = free tier includes 2,000 min/month, but macOS runners bill at 10× → ~200 real macOS minutes/month (about 4–6 builds). Fine for trying it out.

Push triggers `.github/workflows/ios-build.yml` → repo **Actions** tab → latest run → **Artifacts** → download `LanternLite-ipa` (a zip containing `LanternLite.ipa`).

## One-time: AltStore on Windows

1. Install **iTunes** and **iCloud** from apple.com (the *direct downloads*, **not** the Microsoft Store versions) — AltServer needs them.
2. Download **AltServer** for Windows from altstore.io and run it (it sits in the system tray).
3. Connect the iPhone by USB, tap **Trust**. In the AltServer tray menu choose **Install AltStore → your iPhone**, sign in with your Apple ID (handles 2FA).
4. On the iPhone: **Settings → General → VPN & Device Management** → trust your developer certificate. Then **Settings → Privacy & Security → Developer Mode → On** → restart the phone (iOS 16+ requirement).
5. In AltServer tray: **Sideload .ipa** → pick `LanternLite.ipa` → your iPhone.

## Every 7 days

- Keep **AltServer running** on the PC and the iPhone on the same Wi-Fi: AltStore refreshes in the background (enable Background App Refresh for AltStore).
- Or manually: AltStore → My Apps → Refresh All.
- Limit: free Apple IDs can have up to 3 sideloaded apps and 10 app IDs per 7 days.

## Updating after code changes

Push to `main` → wait for the green run → download the new `LanternLite-ipa` artifact → AltServer → Sideload .ipa (it replaces the old one; stories saved in the app's Documents stay).
