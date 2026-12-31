# SPDX-License-Identifier: MIT
"""What a built program's print() writes, byte for byte: to a file and a pipe as CPython writes it (on Windows
"\\n" as "\\r\\n"), and when it is written: at each line on a terminal, and standard error at once.

    python tests/output_test.py [--cc clang] [--snakehead PATH]

On Windows also what a console shows, read back from a console of its own (--console, this file run by itself).
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BYTES = '''import sys


def main() -> None:
    print("one")
    print("\\u00e9\\u65e5\\U0001f600", 2)
    print("a line\\nin a text, a \\r\\n and a \\r alone")
    print("a NUL \\0 stays")
    print("no end", end="")
    print(" but here")
    print("error one", file=sys.stderr)
    # past any buffer, with line ends at every place of one
    for n in (1, 4095, 4096, 8191, 8192, 40000, 131072):
        print(("x" * 61 + "\\n") * (n // 62) + "y" * (n % 62))
    print("\\n" * 5000, end="")
    for i in range(3000):
        print(i, end="\\n" if i % 7 == 0 else ",")
    print("error two\\nof two lines", file=sys.stderr)
    print("the end, without a newline", end="")


main()
'''
WHEN = '''import sys
import time


def main() -> None:
    print("line")
    print("part", end="", file=sys.stderr)
    time.sleep(3)
    print("late")


main()
'''
SHOWN = '''def main() -> None:
    print("first")
    print("caf\\u00e9")
    print("two\\nlines")
    print("last")


main()
'''


def build(snakehead: Path, cc: str, tmp: Path, name: str, text: str) -> str:
    src = tmp / f"{name}.py"
    src.write_text(text, encoding="utf-8")
    b = subprocess.run([str(snakehead), "build", str(src), "--cc", cc, "--build-dir", str(tmp / "out")], capture_output=True, text=True,
                       stdin=subprocess.DEVNULL)
    if b.returncode != 0:
        sys.exit(f"FAIL the build of {name} failed\n{b.stdout}{b.stderr}")
    return b.stdout.strip().splitlines()[-1]


def outputs(cmd: list[str], tmp: Path) -> dict[str, bytes]:
    """The bytes a program writes to pipes and to files. (CPython in UTF-8 and with its buffers.)"""
    env = {k: v for k, v in os.environ.items() if k != "PYTHONUNBUFFERED"} | {"PYTHONUTF8": "1"}
    p = subprocess.run(cmd, capture_output=True, env=env, stdin=subprocess.DEVNULL)
    files = [tmp / "stdout.bin", tmp / "stderr.bin"]
    with open(files[0], "wb") as out, open(files[1], "wb") as err:
        f = subprocess.run(cmd, stdout=out, stderr=err, env=env, stdin=subprocess.DEVNULL)
    found = {"stdout, a pipe": p.stdout, "stderr, a pipe": p.stderr, "stdout, a file": files[0].read_bytes(), "stderr, a file": files[1].read_bytes()}
    if p.returncode != 0 or f.returncode != 0:
        sys.exit(f"FAIL {cmd}: exit status {p.returncode} and {f.returncode}\n{p.stderr!r}")
    return found


def first_difference(a: bytes, b: bytes) -> str:
    at = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
    return f"{len(a)} and {len(b)} bytes, the first difference at {at}: {a[max(0, at - 20):at + 20]!r}, CPython {b[max(0, at - 20):at + 20]!r}"


def arrives(exe: str, fd_of: str) -> str | None:
    """Whether what a waiting program has written is there while it still runs: a line on a terminal, a text
    without a newline on standard error. What is wrong, or None."""
    if fd_of == "terminal":
        import pty
        ours, theirs = pty.openpty()
        p = subprocess.Popen([exe], stdout=theirs, stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL)
        os.close(theirs)
        want = b"line"
    else:
        p = subprocess.Popen([exe], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, stdin=subprocess.DEVNULL)
        assert p.stderr
        ours, want = p.stderr.fileno(), b"part"
    got = os.read(ours, 100)
    running = p.poll() is None
    p.wait()
    return None if want in got and running else f"read {got!r}, the program {'runs' if running else 'has ended'}"


def console_child(exe: str, codepage: int, out: Path) -> None:
    """In a console of its own: runs the program, reads the screen back and writes its rows as JSON."""
    import ctypes
    import msvcrt
    from ctypes import wintypes
    k = getattr(ctypes, "WinDLL")("kernel32", use_last_error=True)
    k.CreateFileW.restype = wintypes.HANDLE
    k.CreateFileW.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, wintypes.LPVOID, wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE]
    k.ReadConsoleOutputCharacterW.argtypes = [wintypes.HANDLE, wintypes.LPWSTR, wintypes.DWORD, wintypes._COORD, ctypes.POINTER(wintypes.DWORD)]
    k.SetConsoleOutputCP(codepage)
    # (the console itself: the standard handles may still be the caller's pipes) read and written, shared, as it is
    handle = k.CreateFileW("CONOUT$", 0xC0000000, 3, None, 3, 0, None)
    r = subprocess.run([exe], stdout=getattr(msvcrt, "open_osfhandle")(handle, 0), stdin=subprocess.DEVNULL)
    rows = []
    for y in range(8):
        text, n = ctypes.create_unicode_buffer(41), wintypes.DWORD()
        k.ReadConsoleOutputCharacterW(handle, text, 40, wintypes._COORD(0, y), ctypes.byref(n))
        rows.append(text.value.rstrip())
    out.write_text(json.dumps({"status": r.returncode, "rows": rows}), encoding="utf-8")


def console(exe: str, codepage: int, tmp: Path) -> list[str]:
    out = tmp / f"console-{codepage}.json"
    subprocess.run([sys.executable, __file__, "--console", exe, str(codepage), str(out)],
                   creationflags=getattr(subprocess, "CREATE_NEW_CONSOLE"), timeout=60)
    if not out.exists():
        return ["(no console could be read)"]
    found = json.loads(out.read_text(encoding="utf-8"))
    return [r for r in found["rows"] if r]


def main() -> int:
    if len(sys.argv) == 5 and sys.argv[1] == "--console":
        console_child(sys.argv[2], int(sys.argv[3]), Path(sys.argv[4]))
        return 0
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    a = ap.parse_args()
    bad = 0

    def check(what: str, wrong: str | None) -> None:
        nonlocal bad
        bad += wrong is not None
        print(f"ok   {what}" if wrong is None else f"FAIL {what}: {wrong}")

    with tempfile.TemporaryDirectory() as made:
        tmp = Path(made)
        exe = build(a.snakehead, a.cc, tmp, "written", BYTES)
        ours, theirs = outputs([exe], tmp), outputs([sys.executable, str(tmp / "written.py")], tmp)
        for what in ours:
            check(what, None if ours[what] == theirs[what] else first_difference(ours[what], theirs[what]))
        end = b"\r\n" if os.name == "nt" else b"\n"
        check("the ends of lines", None if ours["stdout, a file"].startswith(b"one" + end) else repr(ours["stdout, a file"][:20]))
        when = build(a.snakehead, a.cc, tmp, "when", WHEN)
        check("standard error without a newline is there at once", arrives(when, "stderr"))
        if os.name == "nt":
            shown = build(a.snakehead, a.cc, tmp, "shown", SHOWN)
            # (the program's UTF-8 bytes, as the console's code page reads them)
            for page, cafe in ((65001, "caf\u00e9"), (437, "caf\u251c\u2310")):
                rows, want = console(shown, page, tmp), ["first", cafe, "two", "lines", "last"]
                check(f"a console of code page {page}", None if rows == want else f"{ascii(rows)}, expected {ascii(want)}")
        else:
            check("a line on a terminal is there at once", arrives(when, "terminal"))
    print("ALL OK" if bad == 0 else f"{bad} failed")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
