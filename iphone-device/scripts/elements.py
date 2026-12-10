"""Turn WebDriverAgent's /source XML into a short list of visible, labelled elements.

  elements.py list [filter]   ->  one line per element: type, label, tap center
  elements.py find TEXT [n]   ->  prints "x y" of the n-th best match (exact label first)
Reads the WDA /source JSON response on stdin.
"""
import json
import sys
import xml.etree.ElementTree as ET

SKIP_TYPES = {"XCUIElementTypeApplication", "XCUIElementTypeWindow"}


def load():
    raw = json.load(sys.stdin)["value"]
    root = ET.fromstring(raw)
    app = root if root.tag.endswith("Application") else root.find(".//XCUIElementTypeApplication")
    sw = int(float(app.get("width", 0))) if app is not None else 10_000
    sh = int(float(app.get("height", 0))) if app is not None else 10_000
    out = []
    for el in root.iter():
        if el.tag in SKIP_TYPES or el.get("visible") != "true":
            continue
        label = (el.get("label") or el.get("name") or el.get("value") or "").strip()
        if not label:
            continue
        x, y = float(el.get("x", 0)), float(el.get("y", 0))
        w, h = float(el.get("width", 0)), float(el.get("height", 0))
        if w <= 0 or h <= 0:
            continue
        cx, cy = int(x + w / 2), int(y + h / 2)
        if not (0 <= cx <= sw and 0 <= cy <= sh):
            continue
        out.append({
            "type": el.tag.replace("XCUIElementType", ""),
            "label": label.replace("\n", " "),
            "value": (el.get("value") or "").strip(),
            "cx": cx, "cy": cy, "area": w * h,
        })
    return out


def notifications():
    """Print each notification in Notification Center / Lock Screen as one line.

    Each notification is a Button whose label reads "APP, when, title, body"
    (app name in capitals), e.g. "SLACK, 5 minutes ago, Alex, #general, See you at 3".
    Its inner duplicate starts with the time instead, so keying on the capitalised
    app name keeps one line per notification.
    """
    root = ET.fromstring(json.load(sys.stdin)["value"])
    seen, count = set(), 0
    for el in root.iter("XCUIElementTypeButton"):
        label = (el.get("label") or "").strip()
        app = label.split(",", 1)[0].strip()
        if "," not in label or len(app) < 2 or app != app.upper() or not any(c.isalpha() for c in app):
            continue
        if label in seen:
            continue
        seen.add(label)
        count += 1
        print(label.replace("\n", " "))
    if not count:
        print("(no notifications visible)")


def main():
    mode = sys.argv[1]
    if mode == "notifications":
        return notifications()
    els = load()
    if mode == "list":
        f = (sys.argv[2] if len(sys.argv) > 2 else "").lower()
        seen = set()
        for e in els:
            key = (e["type"], e["label"], e["cx"], e["cy"])
            if key in seen or (f and f not in e["label"].lower()):
                continue
            seen.add(key)
            val = f'  value="{e["value"]}"' if e["value"] and e["value"] != e["label"] else ""
            print(f'{e["type"]:<14} "{e["label"][:60]}"  @ {e["cx"]},{e["cy"]}{val}')
    elif mode == "find":
        q = sys.argv[2].lower()
        n = int(sys.argv[3]) if len(sys.argv) > 3 else 1
        # Exact label matches first, then substring matches; within each, the
        # smallest element wins (the row/button itself rather than its container).
        exact = sorted([e for e in els if e["label"].lower() == q], key=lambda e: e["area"])
        part = sorted([e for e in els if q in e["label"].lower() and e not in exact], key=lambda e: e["area"])
        hits = exact + part
        if len(hits) < n:
            sys.exit(1)
        print(hits[n - 1]["cx"], hits[n - 1]["cy"])


if __name__ == "__main__":
    main()
