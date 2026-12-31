# SPDX-License-Identifier: MIT
"""snakehead.log's settings from outside the program (docs/design/log.md, section 5): SNAKEHEAD_LOG, NO_COLOR,
and whether stderr is a terminal, is full or closed, or is a slow pipe whose writes signals interrupt. One program is built once, by the C++ path and for the VM, and run under each
setting; stderr must be CPython's byte for byte, but for the times.

    python tests/log_env_test.py [--cc clang|gcc] [--no-vm]
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tests"))

from oracle import require_oracle  # noqa: E402

PROGRAM = '''\
import os
import sys

from snakehead import log


def each(what: str) -> None:
    for name in ("app", "app.db", "other"):
        x = log.logger(name)
        x.debug("d", what=what)
        x.info("i", a=1, b="x y")
        x.error("e")


def main() -> None:
    each("as it starts")
    log.configure(level=log.ERROR, levels={"app.db": log.INFO})
    each("configured")
    log.configure(sink=log.Json(sys.stderr))
    each("json")
    log.configure(sink=log.Text(sys.stderr))
    log.error("text")
    log.configure(sink=log.pipe(log.stderr(), fails))
    log.error("a complaint")
    if os.path.exists("/dev/full"):
        log.configure(sink=log.tee((0, log.File("/dev/full")), (0, log.stderr())))
        log.info("a full disk")
        log.info("and again")
    print("done")


def fails(r: log.Record) -> log.Record | None:
    raise ValueError("no")


if __name__ == "__main__":
    main()
'''

# Records longer than a pipe holds, and what is loaded beside the program: a signal every 0.3 ms, whose handler
# does not have the system restart a write
MANY = '''\
from snakehead import log

for i in range(400):
    log.info("x", i=i, text="abcdefghij" * 900)
'''
SIGNALS = '''\
#define _GNU_SOURCE
#include <signal.h>
#include <sys/time.h>
static void nothing(int s) { (void)s; }
__attribute__((constructor)) static void start(void)
{
    struct sigaction a = {0};
    a.sa_handler = nothing;
    sigaction(SIGALRM, &a, 0);
    struct itimerval t = {{0, 300}, {0, 300}};
    setitimer(ITIMER_REAL, &t, 0);
}
'''

# SNAKEHEAD_LOG (None: not set), NO_COLOR, whether stderr is a terminal
CASES: list[tuple[str | None, str | None, bool]] = [
    (None, None, False), (None, None, True), (None, "1", True), (None, "", True), ("", None, False), ("debug", None, False), ("error", None, False),
    ("text", None, False), ("json", None, True), ("info,app.db=debug,text", None, False), (" WARNING , app = Debug ,json,, ", None, False),
    ("inf,app=loud,text,app.db=critical", None, False), ("app=debug,app=error", None, False), ("text\x1b[2J", None, False), ("json=debug", None, False),
]

TIMES = [(re.compile(rb'"time":"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{6}Z"'), b'"time":"T"'), (re.compile(rb"\d\d:\d\d:\d\d\.\d{3}"), b"T")]


# (without PYTHONUNBUFFERED, which changes CPython's exit status where a stream is full)
ENVIRON = {k: v for k, v in os.environ.items() if k not in ("SNAKEHEAD_LOG", "NO_COLOR", "PYTHONUNBUFFERED")}


def run(argv: list[str], case: tuple[str | None, str | None, bool], pythonpath: str) -> tuple[int, bytes]:
    spec, no_color, terminal = case
    env = {**ENVIRON, "PYTHONPATH": pythonpath, "TERM": "xterm"}
    if spec is not None:
        env["SNAKEHEAD_LOG"] = spec
    if no_color is not None:
        env["NO_COLOR"] = no_color
    if not terminal:
        r = subprocess.run(argv, env=env, capture_output=True, timeout=60)
        code, err = r.returncode, r.stderr
    else:
        import pty

        ours, theirs = pty.openpty()
        p = subprocess.Popen(argv, env=env, stdout=subprocess.DEVNULL, stderr=theirs)
        os.close(theirs)
        parts: list[bytes] = []
        while True:
            try:
                part = os.read(ours, 65536)
            except OSError:   # (Linux: every writer has gone)
                break
            if not part:
                break
            parts.append(part)
        os.close(ours)
        code, err = p.wait(timeout=60), b"".join(parts).replace(b"\r\n", b"\n")
    for pattern, by in TIMES:
        err = pattern.sub(by, err)
    return code, err


def no_stderr(argv: list[str], how: str, pythonpath: str) -> tuple[int, bytes]:
    """The program with a full or a closed stderr: it goes on."""
    r = subprocess.run(["sh", "-c", f'"$@" {how}', "sh", *argv], env={**ENVIRON, "PYTHONPATH": pythonpath}, stdout=subprocess.PIPE, timeout=60)
    return r.returncode, r.stdout


def interrupted(argv: list[str], library: Path) -> str:
    """What is wrong with the records that arrive, read slowly from a pipe while signals interrupt the writes."""
    p = subprocess.Popen(argv, env={**ENVIRON, "LD_PRELOAD": str(library)}, stderr=subprocess.PIPE)
    assert p.stderr is not None
    parts: list[bytes] = []
    while part := os.read(p.stderr.fileno(), 65536):
        parts.append(part)
        time.sleep(0.0005)
    code = p.wait(timeout=60)
    got = [int(n) for n in re.findall(rb'"msg":"x","i":(\d+),"text":"(?:abcdefghij){900}","file"[^\n]*}\n', b"".join(parts))]
    return "" if code == 0 and got == list(range(400)) else f"exit status {code}, {len(got)} of 400 records whole"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--no-vm", action="store_true")
    a = ap.parse_args()
    require_oracle("tests/log_env_test.py")
    compat = str(ROOT / "cpython-compat")
    cases = [c for c in CASES if not c[2] or sys.platform != "win32"]
    failed = 0
    with tempfile.TemporaryDirectory() as tmp:
        app = Path(tmp) / "log_env.py"
        app.write_text(PROGRAM, encoding="utf-8")
        built = subprocess.run([str(a.snakehead), "build", str(app), "--cc", a.cc], cwd=tmp, capture_output=True, text=True)
        if built.returncode != 0:
            print("FAIL the program does not build\n" + built.stderr)
            return 1
        exe = next(p for p in (Path(tmp) / "build").rglob("log_env*") if p.name in ("log_env.exe", "log_env"))
        sides = {f"C++ ({a.cc})": [str(exe)]}
        if not a.no_vm:
            shvm = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py")], capture_output=True, text=True, check=True).stdout.split()[-1]
            subprocess.run([str(a.snakehead), "build", "--vm", str(app), "-o", str(app.with_suffix(".shbc"))], cwd=tmp, check=True, capture_output=True)
            sides["the VM"] = [shvm, str(app.with_suffix(".shbc"))]
        with ThreadPoolExecutor(os.cpu_count()) as pool:
            want = list(pool.map(lambda c: run([sys.executable, str(app)], c, compat), cases))
            for side, argv in sides.items():
                got = list(pool.map(lambda c, argv=argv: run(argv, c, compat), cases))   # type: ignore[misc]
                for c, w, g in zip(cases, want, got):
                    if w != g:
                        failed += 1
                        print(f"FAIL {side}, SNAKEHEAD_LOG={c[0]!r} NO_COLOR={c[1]!r} terminal={c[2]}")
                        print(f"  CPython ({w[0]}):\n{w[1].decode(errors='replace')}\n  {side} ({g[0]}):\n{g[1].decode(errors='replace')}")
        if sys.platform != "win32":
            for how in ("2>/dev/full", "2>&-") if os.path.exists("/dev/full") else ("2>&-",):
                wanted = no_stderr([sys.executable, str(app)], how, compat)
                for side, argv in sides.items():
                    if (got_one := no_stderr(argv, how, compat)) != wanted:
                        failed += 1
                        print(f"FAIL {side}, {how}: {got_one}, CPython {wanted}")
        if sys.platform == "linux":
            many = Path(tmp) / "log_many.py"
            many.write_text(MANY, encoding="utf-8")
            source, library = Path(tmp) / "signals.c", Path(tmp) / "signals.so"
            source.write_text(SIGNALS, encoding="utf-8")
            subprocess.run([a.cc, "-shared", "-fPIC", "-o", str(library), str(source)], check=True)
            subprocess.run([str(a.snakehead), "build", str(many), "--cc", a.cc], cwd=tmp, check=True, capture_output=True)
            exe = next(p for p in (Path(tmp) / "build").rglob("log_many*") if p.name in ("log_many.exe", "log_many"))
            if why := interrupted([str(exe)], library):
                failed += 1
                print(f"FAIL writes that signals interrupt: {why}")
        if len({w[1] for w in want}) < 10:
            failed += 1
            print("FAIL the settings hardly change what CPython's side writes: the test tests nothing")
    print(f"{len(cases)} settings, {len(sides)} engines: {failed} differ")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
