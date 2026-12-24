# SPDX-License-Identifier: MIT
"""snakehead.log's settings from outside the program (docs/design/log.md, section 5): SNAKEHEAD_LOG, NO_COLOR,
and whether stderr is a terminal. One program is built once, by the C++ path and for the VM, and run under each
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
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tests"))

from oracle import require_oracle  # noqa: E402

PROGRAM = '''\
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


if __name__ == "__main__":
    main()
'''

# SNAKEHEAD_LOG (None: not set), NO_COLOR, whether stderr is a terminal
CASES: list[tuple[str | None, str | None, bool]] = [
    (None, None, False), (None, None, True), (None, "1", True), (None, "", True), ("", None, False), ("debug", None, False), ("error", None, False),
    ("text", None, False), ("json", None, True), ("info,app.db=debug,text", None, False), (" WARNING , app = Debug ,json,, ", None, False),
    ("inf,app=loud,text,app.db=critical", None, False), ("app=debug,app=error", None, False), ("text\x1b[2J", None, False), ("json=debug", None, False),
]

TIMES = [(re.compile(rb'"time":"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{6}Z"'), b'"time":"T"'), (re.compile(rb"\d\d:\d\d:\d\d\.\d{3}"), b"T")]


def run(argv: list[str], case: tuple[str | None, str | None, bool], pythonpath: str) -> tuple[int, bytes]:
    spec, no_color, terminal = case
    env = {k: v for k, v in os.environ.items() if k not in ("SNAKEHEAD_LOG", "NO_COLOR")}
    env.update(PYTHONPATH=pythonpath, TERM="xterm")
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


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "bin" / "main.exe")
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
            subprocess.run([str(a.snakehead), "vm", str(app)], cwd=tmp, check=True, capture_output=True)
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
        if len({w[1] for w in want}) < 10:
            failed += 1
            print("FAIL the settings hardly change what CPython's side writes: the test tests nothing")
    print(f"{len(cases)} settings, {len(sides)} engines: {failed} differ")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
