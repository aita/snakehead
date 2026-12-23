# SPDX-License-Identifier: MIT
"""`snakehead repl` in a terminal (docs/design/repl.md): a pseudo-terminal, keys typed into it, and
what is on the screen compared.

    python tests/repl_tty_test.py [--snakehead EXE] [--shvm EXE] [NAME ...] [--show]

Each case is a list of steps: keys to type, and what must be on the screen before the next step (the
end of the screen's text, its trailing blanks apart). The screen is the Screen below, which knows
the escape sequences the REPL writes and stops at any other. --show prints each case's last screen.
Skipped on Windows, which has no pseudo-terminals.
"""
from __future__ import annotations

import argparse
import os
import re
import select
import subprocess
import sys
import time
import unicodedata
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def width(c: str) -> int:
    if unicodedata.category(c) in ("Mn", "Me", "Cf"):
        return 0
    return 2 if unicodedata.east_asian_width(c) in "WF" else 1


class Screen:
    """A terminal of `rows` by `cols`, its lines above the window kept."""

    def __init__(self, rows: int = 24, cols: int = 80) -> None:
        self.rows, self.cols = rows, cols
        self.lines: list[list[str]] = [[]]   # a cell a column; "" the second one of a wide character
        self.top = 0   # the line the window starts at
        self.y = self.x = 0   # the cursor: a line of `lines`, a column
        self.pending = b""
        self.pasting = False   # whether pastes are asked to be bracketed

    def put(self, c: str) -> None:
        w = width(c)
        if self.x + w > self.cols:
            self.newline()
            self.x = 0
        line = self.lines[self.y]
        if w == 0:
            if self.x > 0 and self.x <= len(line):
                line[self.x - 1] += c
            return
        while len(line) < self.x + w:
            line.append(" ")
        line[self.x] = c
        if w == 2:
            line[self.x + 1] = ""
        self.x += w

    def newline(self) -> None:
        self.y += 1
        if self.y == len(self.lines):
            self.lines.append([])
        self.top = max(self.top, self.y - self.rows + 1)

    def feed(self, data: bytes) -> None:
        data = self.pending + data
        # (a character or a sequence cut by the end of what was read waits for the rest)
        cut = len(data)
        esc = data.rfind(b"\x1b")
        if esc >= 0 and not re.match(rb"\x1b(\[[?0-9;]*[@-~]|[^\[])", data[esc:]):
            cut = esc
        while cut > 0 and len(data) - cut < 3 and cut == len(data):
            try:
                data[:cut].decode()
                break
            except UnicodeDecodeError as e:
                cut = e.start if e.reason == "unexpected end of data" else cut
                break
        text, self.pending = data[:cut].decode(errors="replace"), data[cut:]
        i = 0
        while i < len(text):
            c = text[i]
            if c == "\x1b":
                m = re.compile(r"\x1b\[(\??)([0-9;]*)([@-~])").match(text, i)
                assert m is not None, f"an escape sequence the test's screen does not know: {text[i:i + 12]!r}"
                self.control(m[1], m[2], m[3])
                i = m.end()
                continue
            i += 1
            if c == "\r":
                self.x = 0
            elif c == "\n":
                self.newline()
            elif c == "\b":
                self.x = max(0, self.x - 1)
            elif c != "\a":
                self.put(c)

    def control(self, private: str, args: str, final: str) -> None:
        n = int(args.split(";")[0] or 0) if args else 0
        if private:
            assert final in "hl", f"ESC [ ? {args} {final}"
            if args == "2004":
                self.pasting = final == "h"
        elif final == "A":
            self.y = max(self.top, self.y - max(n, 1))
        elif final == "B":
            for _ in range(max(n, 1)):
                self.newline()
        elif final == "C":
            self.x = min(self.cols - 1, self.x + max(n, 1))
        elif final == "D":
            self.x = max(0, self.x - max(n, 1))
        elif final == "G":
            self.x = max(n, 1) - 1
        elif final == "H":
            assert args in ("", "1;1")
            self.y, self.x = self.top, 0
        elif final == "J":
            if n == 0:
                del self.lines[self.y][self.x:]
                del self.lines[self.y + 1:]
            else:
                # (the whole window: scrolled away, as terminals do)
                self.lines = [[]]
                self.top = self.y = 0
        elif final == "K":
            assert n == 0
            del self.lines[self.y][self.x:]
        else:
            assert final == "m", f"ESC [ {args} {final}"

    def text(self) -> str:
        return "\n".join("".join(line).rstrip() for line in self.lines).rstrip("\n ")


# A step: the keys, then the text the screen must end with. The prompt's own last line is given
# without its trailing blank.
Steps = list[tuple[str, str]]

CASES: dict[str, Steps] = {
    "ctrl_c_stops_a_loop": [
        ("x = 5\n", ">>> x = 5\n>>>"),
        ("while True: pass\n\n", "..."),
        ("\x03", "KeyboardInterrupt\n>>>"),
        ("x\n", ">>> x\n5\n>>>"),
    ],
    "ctrl_c_stops_a_sleep": [
        ("import time\n", ">>>"),
        ("time.sleep(60)\n", "time.sleep(60)"),
        ("\x03", "    time.sleep(60)\nKeyboardInterrupt\n>>>"),
        ("1\n", "1\n>>>"),
    ],
    "ctrl_c_drops_what_is_typed": [
        ("def f():\n", "..."),
        ("    return 1", "    return 1"),
        ("\x03", "KeyboardInterrupt\n>>>"),
        ("f\n", "NameError: name 'f' is not defined\n>>>"),
        ("\x03", "KeyboardInterrupt\n>>>"),
        ("2\n", "2\n>>>"),
    ],
}

# keys at once, before the next step's text is there: the seconds a running chunk gets to start
STARTS = 0.3


def run_case(cmd: list[str], env: dict[str, str], steps: Steps, show: bool, timeout: float) -> str | None:
    """None, or what is wrong."""
    import pty

    pid, fd = pty.fork()
    if pid == 0:
        os.chdir(env["HOME"])
        os.execvpe(cmd[0], cmd, env)
    screen = Screen()
    wrong = None

    def wait_for(want: str) -> bool:
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            if screen.text().endswith(want):
                return True
            ready, _, _ = select.select([fd], [], [], 0.05)
            if ready:
                try:
                    data = os.read(fd, 65536)
                except OSError:
                    data = b""
                if not data:
                    return screen.text().endswith(want)
                screen.feed(data)
        return False

    try:
        if not wait_for(">>>"):
            wrong = f"no prompt:\n{screen.text()}"
        for keys, want in steps if wrong is None else []:
            os.write(fd, keys.encode())
            if not wait_for(want):
                wrong = f"after {keys!r} the screen does not end with\n{want}\n--- it is\n{screen.text()}\n---"
                break
            if not want.endswith(">>>"):
                time.sleep(STARTS)
        if show:
            print(screen.text())
    finally:
        os.close(fd)
        try:
            os.kill(pid, 9)
        except ProcessLookupError:
            pass
        os.waitpid(pid, 0)
    return wrong


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("names", nargs="*")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "bin" / "main.exe")
    ap.add_argument("--shvm", type=Path)
    ap.add_argument("--show", action="store_true")
    args = ap.parse_args()
    if sys.platform == "win32":
        print("skipped: Windows has no pseudo-terminals")
        return 0
    shvm = args.shvm.resolve() if args.shvm else None
    if shvm is None:
        r = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py")], capture_output=True, text=True)
        if r.returncode != 0:
            print(r.stdout + r.stderr + "FAIL: shvm does not build")
            return 1
        shvm = Path(r.stdout.strip().splitlines()[-1])
    home = ROOT / "build" / "repl_tty"
    home.mkdir(parents=True, exist_ok=True)
    env = {**os.environ, "SNAKEHEAD_SHVM": str(shvm), "TERM": "xterm", "HOME": str(home),
           "XDG_STATE_HOME": str(home / "state"), "LC_ALL": "C.UTF-8"}
    failures = 0
    for name in args.names or CASES:
        wrong = run_case([str(args.snakehead.resolve()), "repl"], env, CASES[name], args.show, timeout=20)
        print(f"ok   {name}" if wrong is None else f"FAIL {name}: {wrong}")
        failures += wrong is not None
    print("ALL OK" if failures == 0 else f"{failures} FAILED")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
