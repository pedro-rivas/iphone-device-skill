"""Type text by tapping the keys of the on-screen iOS keyboard, one touch per key.

  keytap.py WDA_URL STATE_DIR TEXT        ("\\n" = return key, "\\b" = delete key)

`iphone.sh type` sends XCUITest key events: fast, but it never touches the keyboard,
so it skips what a finger does: key-by-key timing, the shift key and auto-capitalisation,
switching to the 123 layer. This script finds every key's position in the accessibility
tree (any keyboard language) and taps it.

Facts it relies on (verified on an iPhone 11 Pro Max, iOS 27, Spanish + English keyboard):
- One /actions request per key. A single pointer chain of several taps makes iOS register
  every key twice, and one request with a separate finger per key scrambles the order.
  So each key costs one round trip, about 0.65 s.
- Punctuation and digits are typed with the iOS slide gesture: press the 123 key, slide to
  the character, lift. The keyboard returns to letters by itself, so the layer never has to
  be tracked.
- Characters on the #+= layer are typed as taps: 123, #+=, the character, ABC.
- Shift state comes from the letter keys' labels (they read "Q" while shift is on).
"""
import json
import os
import sys
import time
import urllib.request
import xml.etree.ElementTree as ET

WDA, STATE, TEXT = sys.argv[1], sys.argv[2], sys.argv[3]
SID = None


def req(method, path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    r = urllib.request.Request(WDA + path, data=data, method=method,
                               headers={"Content-Type": "application/json"})
    return json.load(urllib.request.urlopen(r, timeout=60))


def session():
    global SID
    SID = req("GET", "/status").get("sessionId")
    if not SID:
        sys.exit("error: no WDA session (run: iphone.sh start)")


def touch(path):
    req("POST", f"/session/{SID}/actions", {"actions": [
        {"type": "pointer", "id": "f1", "parameters": {"pointerType": "touch"}, "actions": path}]})


def tap(p):
    touch([{"type": "pointerMove", "duration": 0, "x": p[0], "y": p[1]},
           {"type": "pointerDown", "button": 0}, {"type": "pause", "duration": 40},
           {"type": "pointerUp", "button": 0}])


def slide(a, b):
    touch([{"type": "pointerMove", "duration": 0, "x": a[0], "y": a[1]},
           {"type": "pointerDown", "button": 0}, {"type": "pause", "duration": 250},
           {"type": "pointerMove", "duration": 150, "x": b[0], "y": b[1]},
           {"type": "pause", "duration": 80},
           {"type": "pointerUp", "button": 0}])


def keys():
    """Visible keys of the keyboard: list of (label, x, y, w, h)."""
    root = ET.fromstring(req("GET", "/source")["value"])
    kb = next(root.iter("XCUIElementTypeKeyboard"), None)
    if kb is None:
        sys.exit("error: no keyboard on screen (tap a text field first)")
    out = []
    for el in kb.iter():
        if el.tag not in ("XCUIElementTypeKey", "XCUIElementTypeButton") or el.get("visible") != "true":
            continue
        x, y, w, h = (float(el.get(k, 0)) for k in ("x", "y", "width", "height"))
        if w > 0 and h > 0:
            out.append(((el.get("label") or el.get("name") or ""), x + w / 2, y + h / 2, w, h))
    return out


def row(ks, y):
    return sorted((k for k in ks if abs(k[2] - y) < 8), key=lambda k: k[1])


def letters_layout():
    ks = keys()
    letters = {k[0].lower(): (k[1], k[2]) for k in ks if len(k[0]) == 1 and k[0].isalpha()}
    if len(letters) < 20:
        sys.exit("error: the keyboard is not on its letters layer")
    caps = any(len(k[0]) == 1 and k[0].isalpha() and k[0].isupper() for k in ks)
    space = max(ks, key=lambda k: k[3])                       # widest key
    bottom = row(ks, space[2])
    z_row = row(ks, max(y for _, y in letters.values()))
    return {
        "letters": letters, "caps": caps,
        "space": (space[1], space[2]),
        "layer": (bottom[0][1], bottom[0][2]),                # 123 / ABC, bottom left
        "return": (bottom[-1][1], bottom[-1][2]),             # bottom right
        "shift": (z_row[0][1], z_row[0][2]),                  # left of z
        "delete": (z_row[-1][1], z_row[-1][2]),               # right of m
    }


def symbol_layers(L):
    """Map digits/punctuation on the 123 and #+= layers. Cached per keyboard."""
    sig = "".join(sorted(L["letters"]))
    cache = os.path.join(STATE, "keyboard-layout.json")
    try:
        c = json.load(open(cache))
        if c.get("sig") == sig:
            return c["num"], c["sym"], tuple(c["symkey"])
    except Exception:
        pass
    single = lambda ks: {k[0]: (k[1], k[2]) for k in ks if len(k[0]) == 1 and not k[0].isalpha()}
    tap(L["layer"]); time.sleep(0.4)
    ks = keys(); num = single(ks)
    symkey = row(ks, L["shift"][1])[0]                        # #+= sits where shift was
    tap((symkey[1], symkey[2])); time.sleep(0.4)
    sym = {ch: p for ch, p in single(keys()).items() if ch not in num}
    tap(L["layer"]); time.sleep(0.4)                          # back to letters
    json.dump({"sig": sig, "num": num, "sym": sym, "symkey": symkey[1:3]}, open(cache, "w"))
    return num, sym, (symkey[1], symkey[2])


def main():
    session()
    text = TEXT.replace("\\n", "\n").replace("\\b", "\b")
    L = letters_layout()
    caps = L["caps"]
    need_symbols = any(not (c.isalpha() or c in " \n\b") for c in text)
    num, sym, symkey = symbol_layers(L) if need_symbols else ({}, {}, None)
    prev = ""
    for ch in text:
        if ch == "\n":
            tap(L["return"]); caps = True
        elif ch == "\b":
            tap(L["delete"])
        elif ch == " ":
            tap(L["space"])
            if prev in ".?!":
                caps = True
        elif ch.lower() in L["letters"]:
            if ch.isupper() != caps:
                # The model of auto-capitalisation can be wrong (fields that turn it off);
                # read the real state before touching shift.
                caps = letters_layout()["caps"]
                if ch.isupper() != caps:
                    tap(L["shift"])
            tap(L["letters"][ch.lower()])
            caps = False
        elif ch in num:
            slide(L["layer"], num[ch])
        elif ch in sym:
            tap(L["layer"]); tap(symkey); tap(sym[ch]); tap(L["layer"])
        else:
            sys.exit(f"error: no key for {ch!r} on this keyboard (use: iphone.sh type)")
        prev = ch
    print("ok")


main()
