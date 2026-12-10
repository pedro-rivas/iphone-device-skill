# iphone-device — a Claude Code skill for controlling a real iPhone

Lets Claude Code drive a **physical iPhone** plugged into your Mac — screenshots, taps, swipes, typing, opening apps, reading on-screen elements, reading notifications and listening for new ones — the way `adb` drives an Android phone. Claude's built-in iOS Simulator tool can't touch a real device, and iPhone Mirroring is slow; this talks to the phone directly over USB.

Under the hood it uses [WebDriverAgent](https://github.com/appium/WebDriverAgent) (launched by [Appium](https://appium.io)'s XCUITest driver) for UI control, and the phone's system log for notification events.

For Android phones, see the companion skill [android-device-skill](https://github.com/pedro-rivas/android-device-skill).

## Install

```bash
git clone https://github.com/pedro-rivas/iphone-device-skill.git
cp -R iphone-device-skill/iphone-device ~/.claude/skills/
```

Claude Code picks it up automatically. Ask things like *"take a screenshot of my iPhone"*, *"open Settings on my phone and go to General"*, or *"tell me when a notification arrives on my iPhone"*.

## Requirements

- macOS with **Xcode** and an **Apple Development** signing certificate (Xcode → Settings → Accounts)
- **Node.js** 20.19+ / 22.12+
- **Appium 3** with the **XCUITest driver** — `setup` installs both
- An iPhone connected by USB, unlocked, with *Trust this computer* accepted, and:
  - **Settings → Privacy & Security → Developer Mode** on
  - **Settings → Developer → Enable UI Automation** on

## One-time setup

```bash
IPH=~/.claude/skills/iphone-device/scripts/iphone.sh
$IPH doctor              # checks every requirement and prints the fix for anything missing
$IPH setup TEAM_ID       # installs Appium + driver, builds & signs WebDriverAgent for your phone
$IPH start               # launches WebDriverAgent on the phone (~20 s)
```

Find your team ID with `security find-identity -v -p codesigning` — it's the `OU=` of the certificate; `setup` lists your teams if you leave it out. Details and troubleshooting: [`iphone-device/references/setup.md`](iphone-device/references/setup.md).

## Commands

| Command | What it does |
|---|---|
| `shot` | Screenshot, resized so image pixels = tap coordinates (points) |
| `elements [filter]` | Visible elements with labels and tap centers |
| `tap` / `doubletap` / `longpress` / `swipe` / `scroll` / `back` | Touch gestures |
| `find "label"` | Tap an element by its label (scrolls it clear of floating bars first) |
| `type "text"` / `enter` | Keyboard input (fast XCUITest key events) |
| `ktype "text"` | Type by tapping the real on-screen keyboard keys, one touch per key (~0.65 s/key) |
| `autocorrect on\|off` | Keyboard autocorrection and prediction |
| `home`, `launch`, `kill`, `apps` | Apps by bundle id |
| `notifications` | Print everything in Notification Center |
| `notify-watch` | Stream a line each time a notification arrives (app + time) |
| `syslog [regex]` | Raw device log |
| `doctor`, `setup`, `start`, `stop`, `status` | Lifecycle |

```bash
$IPH launch com.apple.Preferences && sleep 1.5 && $IPH find "General" && $IPH shot
```

## Limitations

- The phone must stay unlocked while WebDriverAgent runs.
- iOS redacts notification text in the system log, so `notify-watch` reports *which app* and *when*; `notifications` reads the content.
- Free Apple ID signing expires every 7 days — rerun `setup`.
- Tested on an iPhone 11 Pro Max with iOS 27.2, Xcode 27.2, Appium 3.9.1 and XCUITest driver 12.22.
