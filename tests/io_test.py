# SPDX-License-Identifier: MIT
"""Files as the other tests cannot run them (docs/design/files.md): programs of tests/io with a
standard input, a signal, or few descriptors, compiled and on the register VM, against CPython.

    python tests/io_test.py [--cc clang] [--cc msvc] [--cc gcc] [--no-vm] [--snakehead PATH]

- standard_input.py: input(), sys.stdin's lines and the end of the input, from a pipe and a file;
- interrupted.py: a Ctrl+C ends a read that waits, at once, with KeyboardInterrupt (POSIX: a console
  is needed to send one on Windows; compiled alone: a Ctrl+C ends the register VM);
- interrupted_write.py: the same of a write that waits (POSIX);
- interrupted_child.py: the same of a wait for a child process (POSIX);
- many_children.py: a thousand children leave no descriptor behind (POSIX);
- reaped_child.py: a child whose status the system has taken (POSIX);
- interrupted_end.py: a Ctrl+C while the program's end waits for a thread: its temporary directory is gone (POSIX);
- left_behind.py: temporary files nothing closed are gone when the program has ended;
- broken_output.py: a standard output that cannot be written, and a pipe nobody reads: OSError where the
  program flushes or goes on, status 120 at its end (POSIX);
- closed_output.py: started with an output closed, what is printed goes nowhere, never into another file;
- output_order.py: print(), sys.stdout, its bytes and os.write(1), to a pipe and a file;
- interrupted_print.py: a Ctrl+C ends a print() that waits for its reader (POSIX);
- blocked_print.py: a thread whose print() waits for its reader holds up no other one (compiled, POSIX);
- line_buffering.py: sys.stdout.reconfigure() is print()'s too (POSIX);
- raises.py: a report that cannot be written: status 120 (POSIX);
- long_path.py: a path past Windows' 260 characters;
- many_files.py: a program that lets go of its files does not run out of descriptors (POSIX).
"""
from __future__ import annotations

import argparse
import os
import select
import shutil
import signal
import subprocess
import sys
import time
from collections.abc import Callable
from pathlib import Path

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
PROGRAMS = ROOT / "tests" / "io"
BUILD = ROOT / "build" / "io"
# (PYTHONUNBUFFERED would have CPython write each print() at once, and end otherwise when its reader is gone)
ENV = {**{k: v for k, v in os.environ.items() if k != "PYTHONUNBUFFERED"}, "PYTHONUTF8": "1", "PYTHONIOENCODING": "utf-8"}
INPUT = "Bob é\n41\n\nx y\nlast\nrest\r\nof\rit".encode()   # (universal newlines on Windows alone)


def with_input(cmd: list[str], piped: bool) -> tuple[bytes, int]:
    """The output and the exit status with INPUT as the standard input, a pipe or a file."""
    if piped:
        r = subprocess.run(cmd, input=INPUT, stdout=subprocess.PIPE, cwd=BUILD, env=ENV, timeout=60)
    else:
        (BUILD / "input.txt").write_bytes(INPUT)
        with open(BUILD / "input.txt", "rb") as f:
            r = subprocess.run(cmd, stdin=f, stdout=subprocess.PIPE, cwd=BUILD, env=ENV, timeout=60)
    return r.stdout.replace(b"\r\n", b"\n"), r.returncode


def interrupted(cmd: list[str]) -> tuple[bytes, int]:
    """The output and the exit status when SIGINT comes twice, each while a read waits."""
    p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, cwd=BUILD, env=ENV)
    assert p.stdin is not None and p.stdout is not None
    p.stdin.write(b"first\n")
    p.stdin.flush()
    out = p.stdout.readline()
    # (the process is in the read that waits a moment after it wrote the line)
    for _ in range(2):
        try:
            p.wait(0.5)
        except subprocess.TimeoutExpired:
            p.send_signal(signal.SIGINT)
    try:
        rest, _ = p.communicate(timeout=20)
    except subprocess.TimeoutExpired:
        p.kill()
        rest, _ = p.communicate()
    return out + rest, p.returncode


def interrupted_write(cmd: list[str]) -> tuple[bytes, int]:
    """The same of a program that writes: SIGINT half a second after each line that says what waits next."""
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE, cwd=BUILD, env=ENV)
    assert p.stdout is not None
    out = []
    for line in p.stdout:
        out.append(line)
        if line.startswith(b"a "):
            time.sleep(0.5)
            p.send_signal(signal.SIGINT)
    return b"".join(out), p.wait(60)


def to_file(cmd: list[str]) -> tuple[bytes, int]:
    """The output, to a file, and the exit status."""
    with open(BUILD / "output.txt", "wb") as f:
        r = subprocess.run(cmd, stdin=subprocess.DEVNULL, stdout=f, cwd=BUILD, env=ENV, timeout=60)
    return (BUILD / "output.txt").read_bytes().replace(b"\r\n", b"\n"), r.returncode


def interrupted_print(cmd: list[str]) -> tuple[bytes, int]:
    """What the program says on its errors' output while nobody reads the other one, SIGINT sent after its first
    line; then whether what it prints after the interrupt arrives. (How much of the text before does is not compared.)"""
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=BUILD, env=ENV)
    assert p.stdout is not None and p.stderr is not None
    said = p.stderr.readline()
    time.sleep(0.5)
    p.send_signal(signal.SIGINT)
    if select.select([p.stderr], [], [], 10)[0]:
        said += p.stderr.readline()
    else:
        said += b"(still waiting)"
    out = p.stdout.read()
    return said + out[:20] + out[-14:], p.wait(60)


def errors_first(cmd: list[str]) -> tuple[bytes, int]:
    """The errors' output, read before anything of the other one (or that nothing comes of it), and that one's end."""
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=BUILD, env=ENV)
    assert p.stdout is not None and p.stderr is not None
    said = p.stderr.readline() if select.select([p.stderr], [], [], 20)[0] else b"(held up)"
    return said + p.stdout.read()[-14:], p.wait(60)


def arrived(cmd: list[str]) -> tuple[bytes, int]:
    """What of the output is there after each line on the errors' output, the program waiting for its input."""
    p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=BUILD, env=ENV)
    assert p.stdin is not None and p.stdout is not None and p.stderr is not None
    found = []
    for _ in range(2):
        found.append(p.stderr.readline())
        while select.select([p.stdout], [], [], 0.3)[0]:
            found.append(os.read(p.stdout.fileno(), 1000))
        p.stdin.write(b"\n")
        p.stdin.flush()
    found.append(b"(end)" + p.stdout.read())
    return b"".join(found), p.wait(60)


def interrupted_end(cmd: list[str]) -> tuple[bytes, int]:
    """The same of one whose end waits, and what is left in the directory of temporary files."""
    place = BUILD / "temporary"
    shutil.rmtree(place, ignore_errors=True)
    place.mkdir()
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, cwd=BUILD, env={**ENV, "TMPDIR": str(place)})
    assert p.stdout is not None
    line = p.stdout.readline()
    time.sleep(0.5)
    p.send_signal(signal.SIGINT)
    status = p.wait(60)
    return line + repr(len(list(place.iterdir()))).encode(), status


def leftovers(cmd: list[str]) -> tuple[bytes, int]:
    """The same, and what is left in the directory of temporary files."""
    place = BUILD / "temporary"
    shutil.rmtree(place, ignore_errors=True)
    place.mkdir()
    env = {**ENV, "TMPDIR": str(place), "TEMP": str(place), "TMP": str(place)}
    r = subprocess.run(cmd, stdout=subprocess.PIPE, cwd=BUILD, env=env, timeout=60)
    left = [(p.name[:4], p.read_bytes()) for p in sorted(place.iterdir()) if p.is_file()]
    return r.stdout.replace(b"\r\n", b"\n") + repr((left, len(list(place.iterdir())))).encode(), r.returncode


def full(cmd: list[str]) -> tuple[bytes, int]:
    """The errors' output and the status with a full disk as the standard output."""
    with open("/dev/full", "wb") as f:
        r = subprocess.run(cmd, stdout=f, stderr=subprocess.PIPE, cwd=BUILD, env=ENV, timeout=60)
    return r.stderr, r.returncode


def closed(cmd: list[str]) -> tuple[bytes, int]:
    """Started with the standard output closed, then with the errors' (prog >&-): the other one."""
    out = []
    for fd, other in ((1, "stderr"), (2, "stdout")):
        r = subprocess.run(["sh", "-c", f'exec "$@" {fd}>&-', "sh", *cmd], stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=BUILD, env=ENV, timeout=60)
        out.append((getattr(r, other), r.returncode))
    return repr((out, (BUILD / "closed.txt").read_bytes())).encode(), 0


def full_errors(cmd: list[str]) -> tuple[bytes, int]:
    with open("/dev/full", "wb") as f:
        r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=f, cwd=BUILD, env=ENV, timeout=60)
    return r.stdout, r.returncode


def unread(cmd: list[str]) -> tuple[bytes, int]:
    """The same with a pipe that is closed after its first line."""
    p = subprocess.Popen([*cmd, "loop"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=BUILD, env=ENV)
    assert p.stdout is not None and p.stderr is not None
    line = p.stdout.readline()
    p.stdout.close()
    err = p.stderr.read()
    return line + err, p.wait(60)


def reaped(cmd: list[str]) -> tuple[bytes, int]:
    r = subprocess.run(["sh", "-c", 'trap "" CHLD; exec "$@"', "sh", *cmd], stdout=subprocess.PIPE, cwd=BUILD, env=ENV, timeout=60)
    return r.stdout, r.returncode


def few_descriptors(cmd: list[str]) -> tuple[bytes, int]:
    r = subprocess.run(["sh", "-c", 'ulimit -n 100; exec "$@"', "sh", *cmd], stdout=subprocess.PIPE, cwd=BUILD, env=ENV, timeout=120)
    return r.stdout, r.returncode


def shvm() -> str:
    """The register VM: SNAKEHEAD_SHVM, or built as `snakehead run` builds it."""
    if path := os.environ.get("SNAKEHEAD_SHVM"):
        return path
    script = ROOT / "runtime" / "vm" / "build.py"
    return subprocess.run([sys.executable, str(script), "-o", str(ROOT / "build" / "vm")], check=True,
                          stdout=subprocess.PIPE, text=True).stdout.strip()


def main() -> int:
    require_oracle("tests/io_test.py")
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cc", action="append")
    ap.add_argument("--no-vm", action="store_true", help="not on the register VM")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    args = ap.parse_args()
    # (a shell starts what runs in its background with SIGINT ignored; the programs here would inherit it)
    signal.signal(signal.SIGINT, signal.default_int_handler)
    BUILD.mkdir(parents=True, exist_ok=True)
    ways: list[tuple[str, list[str]]] = [(cc, ["build", "--cc", cc, "--build-dir", str(BUILD / cc.split("=")[0])]) for cc in args.cc or ["clang"]]
    if not args.no_vm and os.name != "nt" and shutil.which("clang++"):
        ways.append(("vm", ["vm"]))
    checks: list[tuple[str, str, Callable[[list[str]], tuple[bytes, int]]]] = [
              ("standard_input, a pipe", "standard_input.py", lambda cmd: with_input(cmd, True)),
              ("standard_input, a file", "standard_input.py", lambda cmd: with_input(cmd, False)),
              ("output_order, a pipe", "output_order.py", lambda cmd: with_input(cmd, True)), ("output_order, a file", "output_order.py", to_file),
              ("left_behind", "left_behind.py", leftovers), ("long_path", "long_path.py", lambda cmd: with_input(cmd, False))]
    if os.name != "nt":
        checks += [("interrupted", "interrupted.py", interrupted), ("interrupted_write", "interrupted_write.py", interrupted_write),
                   ("interrupted_child", "interrupted_child.py", interrupted_write), ("interrupted_print", "interrupted_print.py", interrupted_print),
                   ("interrupted_end", "interrupted_end.py", interrupted_end), ("unread", "broken_output.py", unread),
                   ("blocked_print", "blocked_print.py", errors_first), ("line_buffering", "line_buffering.py", arrived),
                   ("closed", "closed_output.py", closed), ("many_files", "many_files.py", few_descriptors),
                   ("reaped_child", "reaped_child.py", reaped), ("many_children", "many_children.py", few_descriptors)]
    if os.path.exists("/dev/full"):
        checks += [("full", "broken_output.py", full), ("full errors", "raises.py", full_errors)]
    failed = 0
    for way, command in ways:
        built: dict[str, list[str] | None] = {}
        for title, program, run in checks:
            if way == "vm" and program.startswith(("interrupted", "blocked")):
                continue
            source = PROGRAMS / program
            if program not in built:
                if way == "vm":
                    image = str(BUILD / (source.stem + ".shbc"))
                    r = subprocess.run([str(args.snakehead), "build", "--vm", "-o", image, str(source)], capture_output=True, text=True)
                    built[program] = [shvm(), image] if r.returncode == 0 else None
                else:
                    r = subprocess.run([str(args.snakehead), *command, str(source)], capture_output=True, text=True)
                    built[program] = [r.stdout.strip().splitlines()[-1]] if r.returncode == 0 else None
                if built[program] is None:
                    print(f"FAIL {way} {program}: not built\n{r.stdout}{r.stderr}")
                    failed += 1
            cmd = built[program]
            if cmd is None:
                continue
            want, got = run([sys.executable, str(source)]), run(cmd)
            if want == got:
                print(f"ok   {way} {title}")
            else:
                failed += 1
                print(f"FAIL {way} {title}\n  CPython: {want}\n  here:    {got}")
    print("all as CPython" if failed == 0 else f"{failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
