# First-time setup and troubleshooting

## One-time setup

1. **Xcode** installed and selected: `xcode-select -p` should print `/Applications/Xcode.app/...`.
2. **Signing**: an "Apple Development" certificate in the keychain (Xcode → Settings → Accounts → add Apple ID). Find team IDs:
   ```bash
   security find-identity -v -p codesigning
   ```
   The team ID is the `OU=` of the certificate (not the ID in parentheses). `iphone.sh setup` lists them when there's more than one.
3. **iPhone**: connect by USB, unlock, tap *Trust*. Enable **Settings → Privacy & Security → Developer Mode** (phone restarts), then **Settings → Developer → Enable UI Automation**.
4. **Build WDA**:
   ```bash
   ~/.claude/skills/iphone-device/scripts/iphone.sh setup TEAM_ID
   ```
   This installs Appium 3 + the XCUITest driver if missing, builds and signs WebDriverAgent for the connected phone, and saves `IOS_TEAM_ID`, `IOS_WDA_BUNDLE`, `IOS_UDID` in `~/.cache/iphone-device/config`. The build lives in `~/.cache/iphone-device/wda-dd`.
5. `iphone.sh start`, then `iphone.sh doctor` should be all `[ok]`.

The first time WDA is installed, iOS may require trusting the developer: **Settings → General → VPN & Device Management → (your Apple ID) → Trust**.

## Version notes

- Appium 4 needs Node ≥ 22.22.2; Appium 3 works on Node 22.12+. The XCUITest driver 12.x is the line that pairs with Appium 3 — don't `appium driver update xcuitest --unsafe` to 13.x unless Appium is upgraded too.
- After upgrading Xcode or iOS, rerun `setup` to rebuild WDA.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `Timed out while enabling automation mode` | **Enable UI Automation** is off, or the phone is locked. Turn it on in Settings → Developer, unlock, `start` again. |
| `xcodebuild failed with code 65` | Usually the one above, or signing. Run WDA by hand to see the real error: `cd ~/.cache/iphone-device/wda-dd && xcodebuild test-without-building -xctestrun Build/Products/*.xctestrun -destination id=$IOS_UDID` |
| Provisioning profile expired (free Apple ID: every 7 days) | `iphone.sh setup` again |
| `Node version must be at least ...` | Appium version too new for the installed Node: `npm install -g appium@3` |
| `doctor` doesn't find the iPhone | Cable/trust issue; check `xcrun devicectl list devices` shows it as `connected` |
| Taps land in the wrong place | Coordinates must come from the `_pt.png` screenshot (points), not the full-resolution one. Re-screenshot after the keyboard opens/closes. |
| `find` taps the wrong thing | Several elements share the label; use `elements "text"` and tap the right center, or `find "text" 2`. |
| Black screenshots | Phone locked or screen off — ask the user to unlock. |

Logs: `~/.cache/iphone-device/appium.log`, `~/.cache/iphone-device/build.log`.
