---
name: iphone-device
description: Control a PHYSICAL iPhone connected to this Mac by USB — screenshots, taps, swipes, typing, opening apps, reading on-screen elements — through Appium + WebDriverAgent. Use this whenever the user wants to see, drive, test or check something on their real iPhone ("my iPhone", "my phone", "on the device", "open X on my iphone and test it", "take a screenshot of my phone"), including manual QA of their own app on a real device. The built-in iOS Simulator tool cannot touch a real device, and iPhone Mirroring is slow, so prefer this skill for any real-iPhone interaction. Not for simulators (use the iOS Simulator tool) or Android (use adb).
---

# iPhone device control

Drive a real iPhone the way `adb` drives Android: one shell command per action, then a screenshot to see the result.

All commands go through one script:

```bash
IPH=~/.claude/skills/iphone-device/scripts/iphone.sh
```

## How it works

WebDriverAgent (WDA) is a small XCUITest app installed on the phone; it performs touches and returns screenshots and the accessibility tree. Appium launches it and forwards it over USB to `http://localhost:8100`. `iphone.sh` talks to WDA directly with `curl`, which is faster than going through Appium for every action.

## Requirements

- Mac with Xcode (and an Apple Development signing certificate in the keychain)
- Node.js 20.19+ / 22.12+, Appium 3 with the XCUITest driver (`setup` installs both)
- iPhone connected by USB, unlocked, "Trust this computer" accepted
- On the iPhone: **Settings → Privacy & Security → Developer Mode** on, and **Settings → Developer → Enable UI Automation** on

Run `$IPH doctor` first: it checks each of these and prints the fix for anything missing. First-time setup and troubleshooting are in `references/setup.md` — read it when `doctor` reports a problem or `start` fails.

## Start of every session

```bash
$IPH status || $IPH start     # start takes ~20 s; the phone must be unlocked
```

## Commands

| Command | What it does |
|---|---|
| `shot [file]` | Screenshot. Prints the path of a copy resized to the screen's **point** size — read that image; its pixel coordinates are tap coordinates. |
| `elements [filter]` | Visible labelled elements with their tap centers, e.g. `Button "Enviar" @ 379,543`. Cheaper and more precise than guessing from pixels. |
| `tap X Y` / `doubletap X Y` / `longpress X Y [sec]` | Touches, in points |
| `swipe X1 Y1 X2 Y2 [ms]` | Drag or swipe |
| `scroll up\|down` | Scroll the content in the middle of the screen |
| `back` | iOS back gesture (swipe from the left edge) |
| `find "text" [n]` | Tap the n-th visible element whose label matches (exact match first, then contains). If it sits near a screen edge, where floating search/tab bars swallow taps, it is scrolled toward the middle first. Only searches what is on screen — `scroll` first for items further down a list. |
| `type "text"` / `enter` | Type into the focused field / press return. Fast XCUITest key events; never touches the keyboard |
| `ktype "text"` | Type by **tapping the on-screen keyboard keys**, one touch per key (~0.65 s/key). `\n` = return, `\b` = delete. See *Typing on the real keyboard* |
| `autocorrect on\|off` | Turn the keyboard's autocorrection and prediction on or off (WDA switches them off when it starts) |
| `home`, `launch BUNDLE_ID`, `kill BUNDLE_ID` | Home screen, open or close an app |
| `apps [filter]` | Installed apps with their bundle ids |
| `tree` | Full accessibility XML (large — prefer `elements`) |
| `lock` / `unlock` | Lock or wake. Never type the user's passcode. |
| `notifications` | Open Notification Center, print each notification as `APP, when, title, body`, close it again |
| `notify-watch` | Stream one line per notification **as it arrives**: `09:30:57  Clock (com.apple.mobiletimer)  id=E362-BFF5  -> LockScreen, Alert, ...` |
| `syslog [regex]` | Raw device log stream (≈300 lines/s — always filter) |

## Notifications

Reading: `notifications` gives the full text of everything in Notification Center (what's on screen; long lists may need more scrolling). It works from any app and returns there afterwards.

Listening: `notify-watch` reads the phone's system log, where SpringBoard records every notification it accepts — pushes and local ones alike. iOS redacts the text in the log, so the stream tells you **which app and when**; follow up with `notifications` (or a `shot` while the banner is up) for the content. Run it under the Monitor tool so each arrival becomes an event while you keep working:

```
Monitor  command: ~/.claude/skills/iphone-device/scripts/iphone.sh notify-watch 2>&1
         description: "new notifications on the iPhone"   timeout_ms: 1800000   (re-arm on expiry)
```

With `IPHONE_PUSHES=1 iphone.sh notify-watch` it also prints `push received by apsd: ...` lines from Apple's push service — noisy (apsd logs routine keep-alive traffic in the same words), so use it only to debug whether anything reached the phone at all. If no notification line shows up, nothing was shown on the phone — check the sending side (e.g. Slack only pushes to mobile when you're inactive on desktop, by default). It needs only the USB connection, not WDA or Appium. (Verified with local notifications while unlocked; behaviour while locked hasn't been checked yet.) Notifications from apps the user has silenced, or held back by a Focus mode or Scheduled Summary, may not be logged at the moment they are received.

## Typing on the real keyboard

`type` is fast but synthetic: XCUITest injects key events, so the keys are never pressed. Use `ktype` when the test is about typing itself (an editor's per-keystroke handling, undo, autocapitalisation, the 123 layer), or when the user asks for "real" typing:

```bash
$IPH ktype 'Hello, world.\nSecond line'     # \n = return key, \b = delete key
$IPH autocorrect on                          # optional: let iOS autocorrect/predict like a person sees it
```

How it works, and why it's slow:
- It reads every key's position from the accessibility tree, so it works with any keyboard language and screen size. Letters are tapped. Shift is tapped only when the current state (read from the key labels: `Q` vs `q`) differs from the case needed, so auto-capitalisation after return and after `. ` isn't undone.
- Digits and punctuation use the iOS slide gesture: press **123**, slide to the character, lift. The keyboard drops back to letters by itself. Characters on the **#+=** layer are typed as four taps: 123, #+=, the character, ABC. The 123 and #+= layouts are discovered once and cached in `~/.cache/iphone-device/keyboard-layout.json`.
- **One HTTP request per key, ~0.65 s each** (about 90 characters a minute). Don't try to batch:
  - a single W3C pointer chain with several taps makes iOS register **every key twice** (`Plot` → `Plloott`);
  - one request with a separate finger per key **scrambles the order** and drops keys;
  - a pointer chain that moves without lifting turns into a **swipe-typing** stroke;
  - turning off WDA's idle waits (`waitForIdleTimeout`, `animationCoolOffTimeout`) doesn't speed it up.
- So budget about 10 minutes per 1,000 characters. For long texts, type the bulk with `type` and use `ktype` for the parts under test.
- Characters that aren't on the keyboard (accents reached by long-press, emoji) stop with an error; type those with `type`.
- `ktype` does not undo iOS's own text shortcuts: two spaces become `. `, and with `autocorrect on` words can change. Check with a `shot`.

## Working loop

1. `shot` and Read the `_pt.png` it prints (or `elements` when you need exact targets).
2. Do one action.
3. `shot` again before the next tap whenever the layout may have moved. The usual trap: tapping a text field opens the keyboard and pushes the input bar (and its send button) up, so a coordinate from the earlier screenshot now hits something else.

Chain predictable steps in one Bash call with short sleeps (`$IPH tap 207 746 && sleep 1 && $IPH type "hola" && $IPH shot`) to save round trips. Animations need ~0.5–1 s; app launches ~1.5–2 s; network replies longer.

## Examples

**Open an app and look at it**
```bash
$IPH apps claude                 # -> Claude   com.anthropic.claude
$IPH launch com.anthropic.claude && sleep 2 && $IPH shot
```

**Type and send a message in a chat app**
```bash
$IPH elements "chat"             # find the input:  TextView "Chatea con Claude" @ 207,498
$IPH tap 207 498 && sleep 1 && $IPH type "Hola, esto es una prueba" && $IPH shot
# the keyboard moved the send button — read the new screenshot, then:
$IPH find "Enviar" || $IPH tap 379 543
sleep 5 && $IPH shot
```

**Navigate Settings by label**
```bash
$IPH launch com.apple.Preferences && sleep 1.5
$IPH find "General" && sleep 1 && $IPH find "Información" && sleep 1 && $IPH shot
$IPH back && $IPH home
```

**Wait for a notification, then read it**
```bash
# Monitor: iphone.sh notify-watch   -> event "09:41:07  WhatsApp (net.whatsapp.WhatsApp) ..."
$IPH notifications | grep -i whatsapp
```

**Test the user's own app after installing a build**
```bash
xcrun devicectl device install app --device <UDID> path/to/MyApp.app
$IPH launch com.example.myapp && sleep 2 && $IPH elements
# walk the flow: tap / type / shot, checking each screen against what the user expects
```

## Good to know

- The phone must stay unlocked while WDA runs; if screenshots go black or `status` fails, ask the user to unlock it and run `start` again.
- Labels follow the phone's language (e.g. on a Spanish phone: "Configuración", "Buscar", "Enviar"), so check `elements` before using `find`.
- Popups and sheets (permissions, promos) often cover controls — dismiss them first.
- Treat actions with real consequences on the user's real phone (sending messages to people, purchases, deleting data, changing account settings) like anywhere else: confirm with the user first.
- `stop` shuts Appium down when finished. Leaving it running is harmless.
