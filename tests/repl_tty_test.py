# SPDX-License-Identifier: MIT
"""`snakehead repl` in a terminal (docs/design/repl.md): a pseudo-terminal, keys typed into it, and
what is on the screen compared.

    python tests/repl_tty_test.py [--snakehead EXE] [--shvm EXE] [NAME ...] [--show] [--seed S] [--count N]

Each case is a list of steps: keys to type, and what must be on the screen before the next step (the
end of the screen's text, its trailing blanks apart). The screen is the Screen below, which knows
the escape sequences the REPL writes and stops at any other. --show prints each case's last screen.
Then random keys, in windows of several sizes: what the editor changed on the screen must leave it as
drawing it from nothing does.
Skipped on Windows, which has no pseudo-terminals.
"""
from __future__ import annotations

import argparse
import os
import re
import select
import signal
import subprocess
import sys
import tempfile
import time
import unicodedata
from dataclasses import dataclass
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


@dataclass
class Case:
    steps: Steps
    rows: int = 24
    cols: int = 80
    term: str = "xterm"
    history: str = ""   # the history file before
    after: str | None = None   # and after
    resize: tuple[int, tuple[int, int]] | None = None   # before step n: the window's new rows and columns
    cursor: tuple[int, int] | None = None   # where the cursor must be at the end: lines above the last, column
    status: int | None = None   # the exit status, of a session that ends (the terminal is what it was, then)
    end: tuple[str, int] | None = None   # after the steps: a signal to the REPL ("repl") or to its device ("device")


UP, DOWN, RIGHT, LEFT, HOME, END = "\x1b[A", "\x1b[B", "\x1b[C", "\x1b[D", "\x1b[H", "\x1b[F"
DELETE, WORD_LEFT, WORD_RIGHT, BACKSPACE = "\x1b[3~", "\x1b[1;5D", "\x1b[1;5C", "\x7f"


def ctrl(c: str) -> str:
    return chr(ord(c) - 96)


def paste(text: str) -> str:
    return f"\x1b[200~{text}\x1b[201~"


INTERRUPTS: Steps = [
    ("x = 5\r", ">>> x = 5\n>>>"),
    ("while True:\r    pass\r\r", ""),
    (ctrl("c"), "KeyboardInterrupt\n>>>"),
    ("x\r", ">>> x\n5\n>>>"),
]

CASES: dict[str, Case] = {
    "ctrl_c_stops_a_loop": Case([(keys.replace("    ", ""), want) for keys, want in INTERRUPTS]),
    "ctrl_c_stops_a_loop_without_an_editor": Case(INTERRUPTS, term="dumb"),
    "ctrl_c_stops_a_sleep": Case([
        ("import time\r", ">>>"),
        ("time.sleep(60)\r", "time.sleep(60)"),
        (ctrl("c"), "    time.sleep(60)\nKeyboardInterrupt\n>>>"),
        ("1\r", "1\n>>>"),
    ]),
    "ctrl_c_drops_what_is_typed": Case([
        ("def f():\r", "..."),
        ("return 1", "    return 1"),
        (ctrl("c"), "KeyboardInterrupt\n>>>"),
        ("f\r", "NameError: name 'f' is not defined\n>>>"),
        (ctrl("c"), "KeyboardInterrupt\n>>>"),
        ("2\r", "2\n>>>"),
    ]),
    "ctrl_c_drops_what_is_typed_without_an_editor": Case([
        ("def f():\r", "..."),
        ("    return 1", "    return 1"),
        (ctrl("c"), "KeyboardInterrupt\n>>>"),
        ("2\r", "2\n>>>"),
    ], term="dumb"),
    "ctrl_d_ends": Case([("1", ">>> 1"), (ctrl("d") + "\r", ">>> 1\n1\n>>>"), (ctrl("d"), ">>>")], status=0),
    "exit_status": Case([("import sys\r", ">>>"), ("sys.exit(3)\r", "sys.exit(3)")], status=3),
    "keys_in_a_line": Case([
        ("bcd", ">>> bcd"),
        (HOME + '"a' + END + 'e"', '>>> "abcde"'),
        (LEFT * 3 + BACKSPACE + "X", '>>> "abXde"'),
        (LEFT + DELETE + RIGHT + "Y", '>>> "abdYe"'),
        ("\r", ">>> \"abdYe\"\n'abdYe'\n>>>"),
        ("one two three", ">>> one two three"),
        (WORD_LEFT + WORD_LEFT + "2 ", ">>> one 2 two three"),
        (ctrl("k"), ">>> one 2"),
        (HOME + ctrl("y"), ">>> two threeone 2"),
        (END + ctrl("w"), ">>> two threeone"),
        (ctrl("u") + "7 * 6\r", ">>> 7 * 6\n42\n>>>"),
    ]),
    "a_block_is_edited_as_a_whole": Case([
        ("def f(n):\r", ">>> def f(n):\n..."),
        ("if n:\rreturn 1\r", ">>> def f(n):\n...     if n:\n...         return 1\n..."),
        (BACKSPACE + "return 2", "        return 1\n...     return 2"),
        (UP + END + BACKSPACE + "3", "        return 3\n...     return 2"),
        # (Enter above the last line adds a line)
        ("\r", "        return 3\n...\n...     return 2"),
        (BACKSPACE * 3, "        return 3\n...     return 2"),
        (DOWN + END + "\r\r", "    return 2\n...\n>>>"),
        ("f(1), f(0)\r", "(3, 2)\n>>>"),
        (UP + UP, ">>> def f(n):\n...     if n:\n...         return 3\n...     return 2"),
        (LEFT + BACKSPACE + "\"no\"", "...     return\"no\"2"),
        (ctrl("c"), "KeyboardInterrupt\n>>>"),
    ]),
    "history": Case([
        (UP, ">>> old"),
        (UP, ">>> if 1:\n...     2"),
        (UP + UP + UP + UP, ">>> 'first'"),
        (DOWN, ">>> if 1:\n...     2"),
        (DOWN + DOWN, ">>>"),
        ("typ" + UP, ">>> old"),
        (DOWN, ">>> typ"),
        (ctrl("u") + "'日本'\r", ">>> '日本'\n'日本'\n>>>"),
        (UP + "\r", ">>> '日本'\n'日本'\n>>>"),
    ], history="\"'first'\"\n\"if 1:\\n    2\"\nnot json\n\"old\"\n",
       after="\"'first'\"\n\"if 1:\\n    2\"\nnot json\n\"old\"\n\"'日本'\"\n"),
    "searching_the_history": Case([
        (ctrl("r"), "(r-search `')"),
        ("a", "(r-search `a') print(\"abc\")"),
        ("l", "(r-search `al') value = 1"),
        (ctrl("r"), "(failed r-search `al') value = 1"),
        (BACKSPACE, "(r-search `a') print(\"abc\")"),
        (ctrl("r"), "(r-search `a') value = 1"),
        (ctrl("g"), ">>>"),
        (ctrl("r") + "abc\r", ">>> print(\"abc\")\nabc\n>>>"),
    ], history='"value = 1"\n"print(\\"abc\\")"\n'),
    "wide_characters": Case([
        ("'日本語'", ">>> '日本語'"),
        (LEFT + LEFT + BACKSPACE, ">>> '日語'"),
        ("x", ">>> '日x語'"),
        (ctrl("a") + ctrl("k") + "'が'" + LEFT + BACKSPACE, ">>> ''"),   # (か and its mark: one character)
        ("é👍", ">>> 'é👍'"),
    ], cursor=(0, 8)),
    "a_line_longer_than_the_window": Case([
        ("'0123456789abcdef'", ">>> '0123456789abcde\nf'"),
        (HOME + RIGHT + "X" + END, ">>> 'X0123456789abcd\nef'"),
        (LEFT * 3 + "Y", ">>> 'X0123456789abcd\nYef'"),
        (ctrl("a") + ctrl("k") + "'日本語日本語日本語'", ">>> '日本語日本語日\n本語'"),
        ("\r", ">>> '日本語日本語日\n本語'\n'日本語日本語日本語'\n>>>"),
        ("123456789012345", ">>> 123456789012345"),
        ("6", ">>> 1234567890123456"),
        (BACKSPACE, ">>> 123456789012345"),
    ], cols=20, cursor=(0, 19)),
    "a_block_higher_than_the_window": Case([
        (paste("if 1:\n" + "".join(f"    a{i} = {i}\n" for i in range(12))), "...     a11 = 11\n..."),
        (UP * 12 + END, "...     a4 = 4"),
        (DOWN * 12, "...     a11 = 11\n..."),
        ("\r", "...\n>>>"),
        ("a0, a11\r", "(0, 11)\n>>>"),
    ], rows=6),
    "a_new_window_size": Case([
        ("'abcdefghijklmnop'", ">>> 'abcdefghijklmnop'"),
        ("q", "p'q"),
        (BACKSPACE + "\r", ">>> 'abcdefghijklmnop'\n'abcdefghijklmnop'\n>>>"),
    ], resize=(1, (24, 60))),
    "pasting": Case([
        (paste("def f():\n    a = 1\n\n    return a\n\nf()\nf() + 1"), "... f()\n... f() + 1"),
        ("\r\r", "... f() + 1\n...\n2\n>>>"),   # (the last statement's value, as CPython shows it)
        (paste("x = 'a\tb'"), ">>> x = 'a    b'"),
        ("\r", ">>>"),
        ("x\r", "'a\\tb'\n>>>"),
        (UP + UP + ctrl("u") + "3\r", ">>> 3\n3\n>>>"),
    ]),
    "an_error_in_a_pasted_block": Case([
        (paste("a = 1\nb = zz\na = 2\n"), "... a = 2\n..."),
        ("\r", '  File "<stdin>-0", line 2, in <module>\n    b = zz\nNameError: name \'zz\' is not defined\n>>>'),
        ("a\r", "1\n>>>"),
    ]),
    "clearing_the_screen": Case([("1\r", "1\n>>>"), ("22" + ctrl("l"), ">>> 22"), ("\r", ">>> 22\n22\n>>>")]),
    "completing_names": Case([
        ("pri\t", ">>> print("),
        (ctrl("u") + "deficit = def_value = 1\r", ">>>"),
        ("defi\t", ">>> deficit"),
        (ctrl("u") + "def\t", ">>> def\ndef        def_value  deficit"),
        ("_", ">>> def_"),
        ("\t\r", ">>> def_value\n1\n>>>"),
        ("def twice(n): return n * 2\r", ">>>"),
        ("tw\t4)\r", ">>> twice(4)\n8\n>>>"),
        ("tw(4)" + LEFT * 3 + "\t" + END + "\r", ">>> twice(4)\n8\n>>>"),
        ("nothing_like_it\t", ">>> nothing_like_it"),
    ]),
    "completing_attributes": Case([
        ("xs = [3]\r", ">>>"),
        ("xs.app\t4)\r", ">>> xs.append(4)\n>>>"),
        ("xs.\t", ">>> xs.\nappend(   copy(     extend(   insert(   remove(   sort(\nclear(    count(    index(    pop(      reverse("),
        ("so\t)\r", ">>> xs.sort()\n>>>"),
        ("class P:\r", "..."),
        ("def __init__(self): self.value = 5\rdef visit(self): return 1\r\r", ">>>"),
        ("p = P()\r", ">>>"),
        ("p.v\t", ">>> p.v\nvalue   visit("),
        ("a\t.bit_l\t)\r", ">>> p.value.bit_length()\n3\n>>>"),
        ("P.vi\t", ">>> P.visit("),
        (ctrl("u") + "zz.\t", ">>> zz."),
        (ctrl("u") + "_\r", ">>> _\n3\n>>>"),   # (asking for the names changed nothing)
    ]),
    "completing_modules": Case([
        ("import jso\t\r", ">>> import json\n>>>"),
        ("json.dumps\t[1])\r", ">>> json.dumps([1])\n'[1]'\n>>>"),
        ("json.lo\t\t", ">>> json.load\nload(   loads("),
        (ctrl("u") + "from math import fl\t", ">>> from math import floor"),
        ("\r", ">>>"),
        ("from hea\t", ">>> from heapq"),
        (ctrl("u") + "from dataclasses import fie\t\t", ">>> from dataclasses import field\nfield   fields"),
    ]),
    "completing_runs_no_property": Case([
        ("class A:\r", "..."),
        ("@property\rdef b(self):\rwhile True: pass\r" + BACKSPACE + BACKSPACE + "\r", ">>>"),
        ("a = A(); a.c = 'x'\r", ">>>"),
        ("a.b.\t", ">>> a.b."),
        (ctrl("u") + "a.c.upp\t)\r", ">>> a.c.upper()\n'X'\n>>>"),
    ]),
    "function_keys_of_a_linux_console": Case([("1\x1b[[A\x1b[[E2\r", ">>> 12\n12\n>>>")], term="linux"),
    "help_evaluates_once": Case([
        ("n = []\r", ">>>"),
        ("def f():\r", "..."),
        ("n.append(1)\rprint('in f')\rreturn len\r\r", ">>>"),
        ("help(f())\r", ">>> help(f())\nin f\nlen is built in: https://docs.python.org/3.14/library/functions.html#len\n\n>>>"),
        ("n\r", ">>> n\n[1]\n>>>"),
    ]),
    "the_end_mark_in_an_output": Case([
        ("print('a\\x1e0\\nb')\r", ">>> print('a\\x1e0\\nb')\na\x1e0\nb\n>>>"),
        ("'\\x1eA' + chr(30) + 'Z'\r", "'\\x1eA\\x1eZ'\n>>>"),
    ]),
    "ended_by_a_signal": Case([("1 +", ">>> 1 +")], end=("repl", signal.SIGTERM), status=143),
    "ended_by_a_closed_line": Case([("1 +", ">>> 1 +")], end=("repl", signal.SIGHUP), status=129),
    "the_device_ends": Case([("a = [1]\r", ">>>")], end=("device", signal.SIGKILL), status=1),
    "undo": Case([("ab", ">>> ab"), (ctrl("u"), ">>>"), ("\x1f", ">>> ab")]),
}

# keys at once, before the next step's text is there: the seconds a running chunk gets to start
STARTS = 0.3


def run_case(cmd: list[str], env: dict[str, str], case: Case, show: bool, timeout: float) -> str | None:
    """None, or what is wrong."""
    import fcntl
    import pty
    import struct
    import termios

    def set_size(rows: int, cols: int) -> None:
        fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))

    history = Path(env["SNAKEHEAD_HISTORY"])
    history.unlink(missing_ok=True)
    if case.history:
        history.write_text(case.history, encoding="utf-8")
    ready_read, ready_write = os.pipe()
    pid, fd = pty.fork()
    if pid == 0:
        os.read(ready_read, 1)   # (once the window has its size)
        os.chdir(env["HOME"])
        os.execvpe(cmd[0], cmd, {**env, "TERM": case.term})
    set_size(case.rows, case.cols)
    os.write(ready_write, b"x")
    os.close(ready_read)
    os.close(ready_write)
    screen = Screen(case.rows, case.cols)
    status: int | None = None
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

    def settle(seconds: float) -> None:
        end = time.monotonic() + seconds
        while (left := end - time.monotonic()) > 0:
            if select.select([fd], [], [], left)[0]:
                try:
                    screen.feed(os.read(fd, 65536))
                except OSError:
                    return

    try:
        if not wait_for(">>>"):
            wrong = f"no prompt:\n{screen.text()}"
        for n, (keys, want) in enumerate(case.steps) if wrong is None else ():
            if case.resize is not None and case.resize[0] == n:
                set_size(*case.resize[1])
                screen.cols = case.resize[1][1]
                time.sleep(0.1)
            os.write(fd, keys.encode())
            if not wait_for(want):
                wrong = f"after {keys!r} the screen does not end with\n{want}\n--- it is\n{screen.text()}\n---"
                break
            # (what runs has begun, before a Ctrl-C; and nothing more comes after what was wanted)
            settle(STARTS if want == "" or "sleep" in want else 0.03)
            if not screen.text().endswith(want):
                wrong = f"after {keys!r} the screen goes on after\n{want}\n--- to\n{screen.text()}\n---"
                break
        if wrong is None and case.cursor is not None:
            up, column = case.cursor
            at = (screen.text().count("\n") - screen.y, screen.x)
            if at != (up, column):
                wrong = f"the cursor is {at[0]} lines up in column {at[1]}, not {up} and {column}\n{screen.text()}"
        if wrong is None and case.end is not None:
            who, number = case.end
            if who == "repl":
                os.kill(pid, number)
            else:
                children = subprocess.run(["ps", "-o", "pid=", "--ppid", str(pid)], capture_output=True, text=True).stdout
                os.kill(int(children.split()[0]), number)
                settle(0.1)
                os.write(fd, b"x.\t")   # (a Tab: the REPL finds its device gone while it has the terminal)
        if wrong is None and case.status is not None:
            end = time.monotonic() + timeout
            while status is None and time.monotonic() < end:
                settle(0.02)
                done, code = os.waitpid(pid, os.WNOHANG)
                if done:
                    status = os.waitstatus_to_exitcode(code)
            if status != case.status:
                wrong = f"the exit status is {status}, not {case.status}"
            elif not (termios.tcgetattr(fd)[3] & termios.ECHO and termios.tcgetattr(fd)[3] & termios.ICANON):
                wrong = "the terminal is left raw"
            elif screen.pasting:
                wrong = "pastes are left bracketed"
        if wrong is None and case.after is not None and history.read_text(encoding="utf-8") != case.after:
            wrong = f"the history is\n{history.read_text(encoding='utf-8')}"
        if show:
            print(screen.text())
    finally:
        os.close(fd)
        if status is None:
            try:
                os.kill(pid, 9)
            except ProcessLookupError:
                pass
            os.waitpid(pid, 0)
    return wrong


def stopped(cmd: list[str], env: dict[str, str]) -> str | None:
    """^Z: the REPL stopped as a shell expects, the terminal its own meanwhile, and going on after it."""
    import fcntl
    import pty
    import struct
    import termios

    pid, fd = pty.fork()
    if pid == 0:
        # a shell's part: the REPL in a process group of its own, which has the terminal
        signal.signal(signal.SIGTTOU, signal.SIG_IGN)
        fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 80, 0, 0))
        repl = os.fork()
        if repl == 0:
            os.setpgid(0, 0)
            os.tcsetpgrp(0, os.getpid())
            signal.signal(signal.SIGTTOU, signal.SIG_DFL)
            os.execvpe(cmd[0], cmd, {**env, "TERM": "xterm", "SNAKEHEAD_HISTORY": ""})
        _, status = os.waitpid(repl, os.WUNTRACED)
        os.tcsetpgrp(0, os.getpgrp())
        flags = termios.tcgetattr(0)[3]
        print("\r\nstopped" if os.WIFSTOPPED(status) and flags & termios.ECHO and flags & termios.ICANON else "\r\nwrong", flush=True)
        os.read(0, 1)
        os.tcsetpgrp(0, repl)
        os.killpg(repl, signal.SIGCONT)
        _, status = os.waitpid(repl, 0)
        os._exit(os.waitstatus_to_exitcode(status))
    screen = Screen()

    def wait_for(want: str) -> bool:
        end = time.monotonic() + 20
        while time.monotonic() < end and not screen.text().endswith(want):
            if select.select([fd], [], [], 0.05)[0]:
                try:
                    screen.feed(os.read(fd, 65536))
                except OSError:
                    break
        return screen.text().endswith(want)

    try:
        if not wait_for(">>>"):
            return f"no prompt:\n{screen.text()}"
        os.write(fd, b"1 + 2" + ctrl("z").encode())
        if not wait_for("stopped"):
            return f"^Z did not stop it:\n{screen.text()}"
        if screen.pasting:
            return "pastes are left bracketed while it is stopped"
        os.write(fd, b"\r")
        if not wait_for(">>> 1 + 2"):
            return f"what was typed is not shown again:\n{screen.text()}"
        os.write(fd, b"\r")
        return None if screen.pasting and wait_for("3\n>>>") else f"it does not go on:\n{screen.text()}"
    finally:
        os.close(fd)
        os.kill(pid, 9)
        os.waitpid(pid, 0)


def resized_while_drawing(cmd: list[str], env: dict[str, str]) -> str | None:
    """The window's size changing while a drawing waits for the terminal: none of it is lost."""
    import fcntl
    import pty
    import struct
    import termios

    pid, fd = pty.fork()
    if pid == 0:
        os.execvpe(cmd[0], cmd, {**env, "TERM": "xterm", "SNAKEHEAD_HISTORY": ""})
    try:
        got = b""
        while b">>> " not in got:
            got += os.read(fd, 65536)
        fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 1000, 200, 0, 0))
        time.sleep(0.1)
        os.set_blocking(fd, False)
        left = paste("'" + "x" * 150000 + "'").encode()
        while left:
            if select.select([], [fd], [], 5)[1]:
                left = left[os.write(fd, left[:1000]):]
        # drawn in more than the terminal holds: the REPL waits for that to be read, and gets signals there
        got = b""
        for i in range(60):
            fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 1000, 100 + i, 0, 0))
            time.sleep(0.01)
            if select.select([fd], [], [], 0)[0]:
                got += os.read(fd, 500)
        while select.select([fd], [], [], 0.5)[0]:
            got += os.read(fd, 65536)
        os.write(fd, b"\rprint(6 * 7)\r")
        end = time.monotonic() + 20
        while b"42\r\n" not in got and time.monotonic() < end:
            if select.select([fd], [], [], 0.05)[0]:
                got += os.read(fd, 65536)
        return None if b"42\r\n" in got else f"it stopped: {got[-300:]!r}"
    except OSError as e:
        return f"the REPL ended: {e}"
    finally:
        os.close(fd)
        os.kill(pid, 9)
        os.waitpid(pid, 0)


def random_keys(cmd: list[str], env: dict[str, str], seed: int, rounds: int) -> str | None:
    """Random keys: the screen as the editor's changes left it must be the one it draws from nothing
    (^L), the cursor's place too."""
    import fcntl
    import pty
    import random
    import struct
    import termios

    rng = random.Random(seed)
    rows, cols = rng.choice([(24, 80), (6, 20), (10, 13), (4, 40)])
    keys = [UP, DOWN, LEFT, RIGHT, HOME, END, DELETE, BACKSPACE, WORD_LEFT, WORD_RIGHT, "\x1b\r", "\t",
            *map(ctrl, "kuwyrgpn"), "a", "b (", "日本", "が", "x = 1", "👍", " ", "if x:", paste("p\n  q\n"), "\x1f"]
    pid, fd = pty.fork()
    if pid == 0:
        time.sleep(0.1)
        os.execvpe(cmd[0], cmd, {**env, "TERM": "xterm", "SNAKEHEAD_HISTORY": ""})
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
    screen = Screen(rows, cols)

    def settle(seconds: float) -> None:
        while select.select([fd], [], [], seconds)[0]:
            screen.feed(os.read(fd, 65536))

    def window() -> tuple[list[str], int, int]:
        shown = ["".join(line).rstrip() for line in screen.lines[screen.top:]]
        while shown and not shown[-1]:
            shown.pop()
        return shown, screen.y - screen.top, screen.x

    typed: list[str] = []
    try:
        while not screen.text().endswith(">>>"):
            settle(0.1)
        os.write(fd, ctrl("l").encode())   # (the greeting away: the text begins at the window's top)
        settle(0.05)
        for _ in range(rounds):
            some = rng.choices(keys, k=rng.randint(1, 6))
            typed += some
            for k in some:
                os.write(fd, k.encode())
                settle(0.004)
            settle(0.02)
            left = window()
            os.write(fd, ctrl("l").encode())
            settle(0.02)
            if window() != left:
                return f"window {rows}x{cols}, keys {typed!r}\n--- left\n{left}\n--- drawn from nothing\n{window()}"
        return None
    finally:
        os.close(fd)
        os.kill(pid, 9)
        os.waitpid(pid, 0)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("names", nargs="*")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--shvm", type=Path)
    ap.add_argument("--show", action="store_true")
    ap.add_argument("--seed", type=int, default=1, help="the first of the random runs")
    ap.add_argument("--count", type=int, default=4, help="how many random runs")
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
    where = tempfile.TemporaryDirectory()   # (a directory of this run's: its history)
    home = Path(where.name)
    env = {**os.environ, "SNAKEHEAD_SHVM": str(shvm), "HOME": str(home),
           "SNAKEHEAD_HISTORY": str(home / "history"), "LC_ALL": "C.UTF-8"}
    failures = 0
    for name in args.names or CASES:
        wrong = run_case([str(args.snakehead.resolve()), "repl"], env, CASES[name], args.show, timeout=20)
        print(f"ok   {name}" if wrong is None else f"FAIL {name}: {wrong}")
        failures += wrong is not None
    for f in (stopped, resized_while_drawing) if not args.names else ():
        wrong = f([str(args.snakehead.resolve()), "repl"], env)
        print(f"ok   {f.__name__}" if wrong is None else f"FAIL {f.__name__}: {wrong}")
        failures += wrong is not None
    for seed in range(args.seed, args.seed + args.count) if not args.names else ():
        wrong = random_keys([str(args.snakehead.resolve()), "repl"], env, seed, rounds=25)
        print(f"ok   random keys, seed {seed}" if wrong is None else f"FAIL random keys, seed {seed}: {wrong}")
        failures += wrong is not None
    print("ALL OK" if failures == 0 else f"{failures} FAILED")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
