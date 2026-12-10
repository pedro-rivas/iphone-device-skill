#!/usr/bin/env bash
# Control a PHYSICAL iPhone over USB through WebDriverAgent (WDA), launched by Appium.
# Coordinates are in points. `shot` writes a copy resized to exactly the point size,
# so pixel (x, y) in that image == tap coordinate (x, y).
#
# Lifecycle
#   iphone.sh doctor                 check every requirement and say what is missing
#   iphone.sh setup [TEAM_ID]        install Appium 3 + XCUITest driver, build & sign WDA
#   iphone.sh start                  start Appium + WDA on the phone (~30 s first time)
#   iphone.sh stop                   stop Appium (WDA stops with it)
#   iphone.sh status                 is WDA reachable? prints screen size
# Seeing
#   iphone.sh shot [file.png]        screenshot; prints path of the point-sized copy
#   iphone.sh elements [filter]      visible elements with labels and tap centers
#   iphone.sh tree                   full accessibility tree (XML, large)
# Acting
#   iphone.sh tap X Y                tap
#   iphone.sh doubletap X Y          double tap
#   iphone.sh longpress X Y [sec]    long press (default 1 s)
#   iphone.sh swipe X1 Y1 X2 Y2 [ms] drag/swipe (default 300 ms)
#   iphone.sh scroll up|down         scroll content in the middle of the screen
#   iphone.sh back                   iOS back gesture (swipe from left edge)
#   iphone.sh find "text" [n]        tap the n-th (default 1st) visible element whose label matches
#   iphone.sh type "text"            type into the focused field (XCUITest key events, fast)
#   iphone.sh ktype "text"           type by tapping the on-screen keyboard keys (~0.65 s/key);
#                                    "\n" = return, "\b" = delete
#   iphone.sh autocorrect on|off     keyboard autocorrection + prediction (WDA turns them off)
#   iphone.sh enter                  press return
#   iphone.sh home                   home screen
#   iphone.sh launch BUNDLE_ID       open app      (iphone.sh apps  lists bundle ids)
#   iphone.sh kill BUNDLE_ID         close app
#   iphone.sh apps [filter]          installed apps: name and bundle id
#   iphone.sh lock | unlock          lock / wake (passcode entry is the user's job)
# Notifications and logs
#   iphone.sh notifications          open Notification Center, print every notification, close it
#   iphone.sh notify-watch           stream one line per notification as it arrives (app, time)
#   iphone.sh syslog [regex]         stream the raw device log (optionally filtered)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STATE="${IPHONE_STATE_DIR:-$HOME/.cache/iphone-device}"
CONF="$STATE/config"
mkdir -p "$STATE"
[ -f "$CONF" ] && . "$CONF"
WDA="${WDA_URL:-http://localhost:8100}"
APPIUM_PORT="${APPIUM_PORT:-4723}"
DD="$STATE/wda-dd"
WDA_PROJ="$HOME/.appium/node_modules/appium-xcuitest-driver/node_modules/appium-webdriveragent"

die() { echo "error: $*" >&2; exit 1; }

detect_udid() {
  [ -n "${IOS_UDID:-}" ] && { echo "$IOS_UDID"; return; }
  local j; j=$(mktemp)
  xcrun devicectl list devices --json-output "$j" >/dev/null 2>&1 || true
  python3 - "$j" <<'PY'
import json,sys
try: d=json.load(open(sys.argv[1]))["result"]["devices"]
except Exception: sys.exit(0)
for x in d:
    h=x.get("hardwareProperties",{})
    if h.get("reality")=="physical" and h.get("deviceType")=="iPhone":
        print(h.get("udid","")); break
PY
  rm -f "$j"
}

wda_up() { curl -s --max-time 3 "$WDA/status" 2>/dev/null | grep -q '"ready" : true\|"ready":true'; }
need_wda() { wda_up || die "WDA is not reachable at $WDA. Run: $0 start"; }

SID=""
session() {
  [ -n "$SID" ] && return
  SID=$(curl -s --max-time 5 "$WDA/status" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("sessionId") or "")')
  if [ -z "$SID" ]; then
    SID=$(curl -s -X POST "$WDA/session" -H 'Content-Type: application/json' \
      -d '{"capabilities":{"alwaysMatch":{}}}' | python3 -c 'import sys,json;print(json.load(sys.stdin)["sessionId"])')
  fi
}
post() { session; local body='{}'; [ $# -ge 2 ] && body=$2
  curl -s -X POST "$WDA/session/$SID/$1" -H 'Content-Type: application/json' -d "$body"; }

gesture() { # x1 y1 x2 y2 move_ms hold_ms [taps]
  post actions "$(python3 - "$@" <<'PY'
import json,sys
x1,y1,x2,y2,ms,hold=map(float,sys.argv[1:7]); taps=int(sys.argv[7]) if len(sys.argv)>7 else 1
acts=[]
for i in range(taps):
    acts += [{"type":"pointerMove","duration":0,"x":x1,"y":y1},{"type":"pointerDown","button":0}]
    if hold: acts.append({"type":"pause","duration":hold})
    acts += [{"type":"pointerMove","duration":ms,"x":x2,"y":y2},{"type":"pointerUp","button":0}]
    if i < taps-1: acts.append({"type":"pause","duration":80})
print(json.dumps({"actions":[{"type":"pointer","id":"f1","parameters":{"pointerType":"touch"},"actions":acts}]}))
PY
)" >/dev/null && echo ok
}

screen_size() { curl -s "$WDA/window/size" | python3 -c 'import sys,json;v=json.load(sys.stdin)["value"];print(int(v["width"]),int(v["height"]))'; }

cmd=${1:-help}; shift || true
case "$cmd" in
  doctor)
    ok() { printf '  [ok]   %s\n' "$1"; }; bad() { printf '  [MISS] %s\n         -> %s\n' "$1" "$2"; }
    echo "iphone-device doctor"
    xcodebuild -version >/dev/null 2>&1 && ok "Xcode $(xcodebuild -version | head -1 | cut -d' ' -f2)" || bad "Xcode" "install Xcode from the App Store, then: sudo xcode-select -s /Applications/Xcode.app"
    command -v node >/dev/null && ok "Node $(node -v)" || bad "Node.js" "install Node 20.19+ or 22.12+ (nvm install 22)"
    command -v appium >/dev/null && ok "Appium $(appium --version)" || bad "Appium" "$0 setup"
    appium driver list --installed 2>&1 | grep -q xcuitest && ok "XCUITest driver" || bad "XCUITest driver" "$0 setup"
    u=$(detect_udid); [ -n "$u" ] && ok "iPhone connected ($u)" || bad "iPhone" "connect by USB, unlock it, tap Trust; enable Settings > Privacy & Security > Developer Mode"
    [ -n "${IOS_TEAM_ID:-}" ] && ok "Team ID $IOS_TEAM_ID" || bad "Signing team" "$0 setup TEAM_ID   (find it: security find-identity -v -p codesigning)"
    ls "$DD"/Build/Products/*.xctestrun >/dev/null 2>&1 && ok "WDA built ($DD)" || bad "WebDriverAgent build" "$0 setup"
    curl -s --max-time 2 "localhost:$APPIUM_PORT/status" | grep -q ready && ok "Appium server running" || bad "Appium server" "$0 start"
    wda_up && ok "WDA reachable ($(screen_size | tr ' ' x) pt)" || bad "WDA on phone" "$0 start  (and Settings > Developer > Enable UI Automation on the phone)"
    ;;

  setup)
    team=${1:-${IOS_TEAM_ID:-}}
    if [ -z "$team" ]; then
      teams=$(security find-certificate -a -c "Apple Development" -p 2>/dev/null | awk '/BEGIN/{c=""} {c=c $0 "\n"} /END/{printf "%s", c | "openssl x509 -noout -subject"; close("openssl x509 -noout -subject")}' | sed -n 's/.*OU=\([A-Z0-9]*\), O=\([^,]*\).*/\1  \2/p' | sort -u)
      n=$(printf '%s\n' "$teams" | grep -c . || true)
      [ "$n" = 1 ] && team=$(printf '%s' "$teams" | cut -d' ' -f1)
      [ -z "$team" ] && { echo "Pass your Apple team ID: $0 setup TEAM_ID"; echo "Teams found in your keychain:"; printf '%s\n' "$teams"; exit 1; }
    fi
    bundle=${IOS_WDA_BUNDLE:-com.$(whoami | tr -cd 'a-z0-9').WebDriverAgentRunner}
    command -v appium >/dev/null && appium --version | grep -q '^3\.' || { echo "Installing Appium 3..."; npm install -g appium@3 >/dev/null; }
    appium driver list --installed 2>&1 | grep -q xcuitest || { echo "Installing XCUITest driver..."; appium driver install xcuitest; }
    udid=$(detect_udid); [ -n "$udid" ] || die "no physical iPhone found; connect it by USB and unlock it"
    printf 'IOS_TEAM_ID=%s\nIOS_WDA_BUNDLE=%s\nIOS_UDID=%s\n' "$team" "$bundle" "$udid" > "$CONF"
    echo "Building WebDriverAgent for $udid (team $team, bundle $bundle). Takes 1-3 min..."
    xcodebuild build-for-testing -project "$WDA_PROJ/WebDriverAgent.xcodeproj" -scheme WebDriverAgentRunner \
      -destination "id=$udid" -allowProvisioningUpdates DEVELOPMENT_TEAM="$team" CODE_SIGN_IDENTITY="Apple Development" \
      PRODUCT_BUNDLE_IDENTIFIER="$bundle" -derivedDataPath "$DD" > "$STATE/build.log" 2>&1 \
      || { grep -E "error:" "$STATE/build.log" | head -10; die "build failed, full log: $STATE/build.log"; }
    echo "Built. Config saved to $CONF. Next: $0 start"
    ;;

  start)
    wda_up && { echo "already running ($(screen_size | tr ' ' x) pt)"; exit 0; }
    [ -n "${IOS_TEAM_ID:-}" ] && [ -d "$DD" ] || die "not set up yet. Run: $0 setup"
    udid=$(detect_udid); [ -n "$udid" ] || die "no physical iPhone connected"
    if ! curl -s --max-time 2 "localhost:$APPIUM_PORT/status" | grep -q ready; then
      nohup appium --port "$APPIUM_PORT" --log-level warn > "$STATE/appium.log" 2>&1 &
      echo $! > "$STATE/appium.pid"
      for _ in $(seq 1 40); do curl -s --max-time 1 "localhost:$APPIUM_PORT/status" | grep -q ready && break; sleep 0.5; done
    fi
    echo "Launching WebDriverAgent on the phone (keep it unlocked)..."
    caps=$(python3 -c 'import json,sys;print(json.dumps({"capabilities":{"alwaysMatch":{"platformName":"iOS","appium:automationName":"XCUITest","appium:udid":sys.argv[1],"appium:xcodeOrgId":sys.argv[2],"appium:xcodeSigningId":"Apple Development","appium:updatedWDABundleId":sys.argv[3],"appium:derivedDataPath":sys.argv[4],"appium:usePrebuiltWDA":True,"appium:newCommandTimeout":86400,"appium:wdaLaunchTimeout":180000}}}))' "$udid" "$IOS_TEAM_ID" "$IOS_WDA_BUNDLE" "$DD")
    r=$(curl -s -X POST "localhost:$APPIUM_PORT/session" -H 'Content-Type: application/json' -d "$caps" --max-time 300)
    if wda_up; then echo "ready ($(screen_size | tr ' ' x) pt)"; else
      echo "$r" | python3 -c 'import sys,json;print(json.load(sys.stdin)["value"].get("message","")[:600])' 2>/dev/null || echo "$r" | head -c 600
      die "WDA did not start. See references/setup.md > Troubleshooting"; fi
    ;;

  stop)
    [ -f "$STATE/appium.pid" ] && kill "$(cat "$STATE/appium.pid")" 2>/dev/null && rm -f "$STATE/appium.pid" && echo stopped || echo "no Appium started by this script"
    ;;

  status) wda_up && echo "ready ($(screen_size | tr ' ' x) pt)" || { echo "not running"; exit 1; } ;;

  shot)
    need_wda
    out=${1:-$STATE/shot.png}
    curl -s "$WDA/screenshot" | python3 -c 'import sys,json,base64;open(sys.argv[1],"wb").write(base64.b64decode(json.load(sys.stdin)["value"]))' "$out"
    read -r w h < <(screen_size)
    small="${out%.png}_pt.png"
    sips -z "$h" "$w" "$out" --out "$small" >/dev/null
    echo "$small" ;;

  elements) need_wda; curl -s "$WDA/source" | python3 "$HERE/elements.py" list "${1:-}" ;;
  tree)     need_wda; curl -s "$WDA/source" | python3 -c 'import sys,json;print(json.load(sys.stdin)["value"])' ;;
  find)
    need_wda
    n=${2:-1}
    locate() { curl -s "$WDA/source" | python3 "$HERE/elements.py" find "$1" "$n"; }
    xy=$(locate "$1") || { echo "not found: $1  (try: $0 elements)"; exit 1; }
    read -r x y <<<"$xy"; read -r w h < <(screen_size)
    # Floating bars (search fields, tab bars, toolbars) sit over the screen edges and
    # swallow taps. If the match is near an edge, scroll it toward the middle first;
    # a fixed element (a tab bar button) doesn't move and is tapped where it is.
    if [ "$y" -gt $((h*82/100)) ] || [ "$y" -lt $((h*13/100)) ]; then
      d=$(( y - h/2 )); [ $d -gt $((h*35/100)) ] && d=$((h*35/100)); [ $d -lt $((-h*35/100)) ] && d=$((-h*35/100))
      gesture $((w/2)) $((h/2 + d/2)) $((w/2)) $((h/2 - d/2)) 400 50 >/dev/null; sleep 0.8
      xy=$(locate "$1") || { echo "lost \"$1\" after scrolling; run: $0 elements"; exit 1; }
      read -r x y <<<"$xy"
    fi
    gesture "$x" "$y" "$x" "$y" 0 50 >/dev/null; echo "tapped \"$1\" at $x,$y" ;;

  tap)       need_wda; gesture "$1" "$2" "$1" "$2" 0 50 ;;
  doubletap) need_wda; gesture "$1" "$2" "$1" "$2" 0 30 2 ;;
  longpress) need_wda; gesture "$1" "$2" "$1" "$2" 0 "$(python3 -c "print(int(float('${3:-1}')*1000))")" ;;
  swipe)     need_wda; gesture "$1" "$2" "$3" "$4" "${5:-300}" 50 ;;
  scroll)    need_wda; read -r w h < <(screen_size); cx=$((w/2))
             case "${1:-down}" in down) gesture $cx $((h*7/10)) $cx $((h*3/10)) 300 50;; up) gesture $cx $((h*3/10)) $cx $((h*7/10)) 300 50;; *) die "scroll up|down";; esac ;;
  back)      need_wda; read -r w h < <(screen_size); gesture 2 $((h/2)) $((w*3/4)) $((h/2)) 250 0 ;;
  type)      need_wda; post wda/keys "$(python3 -c 'import json,sys;print(json.dumps({"value":list(sys.argv[1])}))' "$1")" >/dev/null && echo ok ;;
  ktype)     need_wda; session; python3 "$HERE/keytap.py" "$WDA" "$STATE" "$1" ;;
  autocorrect)
    need_wda; v=0; [ "${1:-}" = on ] && v=1
    post appium/settings "{\"settings\":{\"keyboardAutocorrection\":$v,\"keyboardPrediction\":$v}}" >/dev/null && echo "autocorrect ${1:-off}" ;;
  enter)     need_wda; post wda/keys '{"value":["\n"]}' >/dev/null && echo ok ;;
  home)      need_wda; curl -s -X POST "$WDA/wda/homescreen" >/dev/null && echo ok ;;
  launch)    need_wda; post wda/apps/launch "{\"bundleId\":\"$1\"}" >/dev/null && echo ok ;;
  kill)      need_wda; post wda/apps/terminate "{\"bundleId\":\"$1\"}" >/dev/null && echo ok ;;
  lock)      need_wda; post wda/lock >/dev/null && echo ok ;;
  unlock)    need_wda; post wda/unlock >/dev/null && echo ok ;;
  apps)
    udid=$(detect_udid); j=$(mktemp)
    xcrun devicectl device info apps --device "$udid" --include-default-apps --json-output "$j" >/dev/null 2>&1 || die "could not list apps"
    python3 - "$j" "${1:-}" <<'PY'
import json,sys
apps=json.load(open(sys.argv[1]))["result"]["apps"]; f=sys.argv[2].lower()
for a in sorted(apps,key=lambda a:a.get("name","").lower()):
    n=a.get("name",""); b=a.get("bundleIdentifier","")
    if f in n.lower() or f in b.lower(): print(f"{n:30} {b}")
PY
    rm -f "$j" ;;

  notifications)
    need_wda
    read -r w h < <(screen_size)
    gesture 80 3 80 $((h*2/3)) 350 0 >/dev/null; sleep 1.2      # pull down from the top-left: Notification Center
    curl -s "$WDA/source" | python3 "$HERE/elements.py" notifications || true
    gesture $((w/2)) $((h-6)) $((w/2)) $((h/3)) 300 0 >/dev/null # swipe up from the bottom edge: close it
    ;;

  notify-watch)
    udid=$(detect_udid); [ -n "$udid" ] || die "no physical iPhone connected"
    names="$STATE/app-names.json"
    if [ ! -s "$names" ] || [ -n "$(find "$names" -mtime +1 2>/dev/null)" ]; then
      j=$(mktemp)
      xcrun devicectl device info apps --device "$udid" --include-default-apps --json-output "$j" >/dev/null 2>&1 \
        && python3 -c 'import json,sys;a=json.load(open(sys.argv[1]))["result"]["apps"];json.dump({x["bundleIdentifier"]:x.get("name","") for x in a},open(sys.argv[2],"w"))' "$j" "$names" || true
      rm -f "$j"
    fi
    exec node "$HERE/syslog.mjs" "$udid" --notifications "$names" ;;

  syslog)
    udid=$(detect_udid); [ -n "$udid" ] || die "no physical iPhone connected"
    exec node "$HERE/syslog.mjs" "$udid" ${1:+"$1"} ;;

  *) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; [ "$cmd" = help ] || exit 1 ;;
esac
