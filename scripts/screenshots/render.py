#!/usr/bin/env python3
"""Render docs/images/*.png from the real plugin running against the test stub.

Run from the repository root: python3 scripts/screenshots/render.py [scene ...]
Needs nvim, tmux and Chrome or Chromium. No bridge or ServiceNow instance is contacted.
"""
import html
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

# scene: (columns, rows, text to wait for, window title)
SCENES = {
    "save": (100, 21, "Pushed", "Saving with :w"),
    "update-set": (112, 24, "Save anyway", "Saving while the Default update set is selected"),
    "conflict": (100, 24, "Overwrite", "The record changed on the instance"),
    "compare": (150, 21, "read-only", ":NowSync compare acmeuat"),
    "queue": (100, 12, "Pending Saves", ":NowSync queue"),
    "logs": (100, 12, "Nightly", ":NowSync logs"),
    "lint": (120, 14, "GlideRecord", "Code warnings"),
}
FG, BG = "#e0e2ea", "#14161b"
BASIC = ["#07080d", "#ffc0b9", "#b3f6c0", "#fce094", "#a6dbff", "#ffcaff", "#8cf8f7", "#eef1f8"]
SGR = re.compile(r"\x1b\[([0-9;:]*)m")
OUT = os.path.join("docs", "images")


def colour(parts, i):
    """Colour after a 38/48 code: returns (css colour, next index)."""
    if parts[i + 1] == "2":
        return "#%02x%02x%02x" % tuple(int(x) for x in parts[i + 2:i + 5]), i + 5
    n = int(parts[i + 2])
    if n < 16:
        return BASIC[n % 8], i + 3
    if n >= 232:
        return "#" + "%02x" % (8 + (n - 232) * 10) * 3, i + 3
    n -= 16
    return "#%02x%02x%02x" % tuple(0 if c == 0 else 55 + c * 40 for c in (n // 36, n // 6 % 6, n % 6)), i + 3


def apply(style, codes):
    parts = [p for p in re.sub(r"\b4:(\d)", r"4", codes).replace(":", ";").split(";")] or ["0"]
    i = 0
    while i < len(parts):
        n = int(parts[i] or 0)
        i += 1
        if n == 0:
            style.clear()
        elif n in (38, 48):
            style["fg" if n == 38 else "bg"], i = colour(parts, i - 1)
        elif n == 58:
            _, i = colour(parts, i - 1)
        elif 30 <= n <= 37 or 90 <= n <= 97:
            style["fg"] = BASIC[n % 10]
        elif 40 <= n <= 47:
            style["bg"] = BASIC[n % 10]
        elif n in (1, 3, 4, 7):
            style[n] = True
        elif n in (22, 23, 24, 27, 39, 49):
            style.pop({22: 1, 23: 3, 24: 4, 27: 7, 39: "fg", 49: "bg"}[n], None)


def css(style):
    fg, bg = style.get("fg", FG), style.get("bg", BG)
    if style.get(7):
        fg, bg = bg, fg
    out = f"color:{fg};background:{bg}"
    out += ";font-weight:bold" if style.get(1) else ""
    out += ";font-style:italic" if style.get(3) else ""
    return out + (";text-decoration:underline" if style.get(4) else "")


def to_html(screen, cols, title):
    style, rows = {}, []
    for line in screen.split("\n"):
        cells, pos, width = [], 0, 0
        for m in [*SGR.finditer(line), None]:
            text = line[pos:m.start() if m else len(line)]
            if text:
                cells.append(f'<span style="{css(style)}">{html.escape(text)}</span>')
                width += len(text)
            if m:
                apply(style, m.group(1))
                pos = m.end()
        if width < cols:
            cells.append(f'<span style="{css(style)}">{" " * (cols - width)}</span>')
        rows.append(f"<div>{''.join(cells)}</div>")
    return f"""<meta charset="utf-8"><style>
body {{ margin: 0; background: {BG}; color: {FG}; }}
header {{ height: 32px; line-height: 32px; background: #2c2e33; color: #c4c6cd; text-align: center;
  font: 13px/32px sans-serif; }}
main {{ padding: 10px; font: 15px/20px "JetBrains Mono", "JetBrainsMono Nerd Font Mono", "Noto Sans Mono", monospace;
  font-variant-ligatures: none; white-space: pre; }}
main div {{ height: 20px; overflow: hidden; }} span {{ display: inline-block; height: 20px; }}
</style><header>{html.escape(title)}</header><main>{''.join(rows)}</main>"""


def shoot(scene, chrome):
    cols, rows, marker, title = SCENES[scene]
    with tempfile.TemporaryDirectory() as tmp:
        tmux = ["tmux", "-L", "nowsync-demo", "-f", os.devnull]
        subprocess.run([*tmux, "new-session", "-d", "-s", scene, "-x", str(cols), "-y", str(rows),
                        "-e", "NOWSYNC_DEMO_DIR=" + tmp, "-e", "NOWSYNC_DEMO_SCENE=" + scene,
                        ";", "set", "-g", "status", "off", ";", "resize-window", "-x", str(cols), "-y", str(rows),
                        ";", "respawn-pane", "-k", "nvim --clean -u scripts/screenshots/demo.lua"], check=True)
        try:
            screen, end = "", time.time() + 20
            while marker not in SGR.sub("", screen):
                if time.time() > end:
                    sys.exit(f"{scene}: {marker!r} did not appear:\n{SGR.sub('', screen)}")
                time.sleep(0.3)
                screen = subprocess.run([*tmux, "capture-pane", "-e", "-p", "-t", scene],
                                        capture_output=True, text=True, check=True).stdout
            time.sleep(1)
            screen = subprocess.run([*tmux, "capture-pane", "-e", "-p", "-t", scene],
                                    capture_output=True, text=True, check=True).stdout.rstrip("\n")
        finally:
            subprocess.run([*tmux, "kill-server"], check=False)
        lines = screen.split("\n")
        screen = "\n".join(lines + [""] * (rows - len(lines)))
        page = os.path.join(tmp, "page.html")
        with open(page, "w") as fd:
            fd.write(to_html(screen, cols, title))
        target = os.path.abspath(os.path.join(OUT, scene + ".png"))
        subprocess.run([chrome, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=2",
                        "--user-data-dir=" + os.path.join(tmp, "chrome"), "--screenshot=" + target,
                        f"--window-size={cols * 9 + 20},{rows * 20 + 52}", "file://" + page],
                       check=True, capture_output=True, timeout=60)
        print(target)
        print(SGR.sub("", screen))


def main():
    chrome = next(filter(None, map(shutil.which, ("google-chrome-stable", "google-chrome", "chromium"))), None)
    if not chrome or not shutil.which("tmux"):
        sys.exit("Needs tmux and Chrome or Chromium.")
    os.makedirs(OUT, exist_ok=True)
    for scene in sys.argv[1:] or SCENES:
        shoot(scene, chrome)


if __name__ == "__main__":
    main()
