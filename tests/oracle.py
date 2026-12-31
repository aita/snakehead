# SPDX-License-Identifier: MIT
"""CPython 3.14 as the tests' oracle (X1).

Every test that compares a compiled program with CPython runs the program under the CPython that
runs the test, and that CPython must be 3.14: the reference version of Snakehead 3.1. Another
version is refused with a message that says so, never used instead (an older one gives other
results where 3.12 and 3.14 differ: the standard library's text, `sum()` of floats, Unicode 15
against 16, a dataclass's comparison of fields, the form of a traceback).

    from oracle import require_oracle
    require_oracle("tests/corpus_test.py")                  # the CPython running this one
    require_oracle("tests/expect_test.py", "/usr/bin/python3.12")   # another one: refused

`python tests/oracle.py [EXE ...]` prints each interpreter's version and exits 2 if one is not 3.14.
"""
from __future__ import annotations

import subprocess
import sys

ORACLE = (3, 14)


def version_of(exe: str | None = None) -> tuple[int, int]:
    """The (major, minor) version of the CPython at [exe] (default: this one)."""
    if exe is None or exe == sys.executable:
        return (sys.version_info[0], sys.version_info[1])
    r = subprocess.run([exe, "-c", "import sys; print(*sys.version_info[:2])"], capture_output=True, text=True)
    if r.returncode != 0:
        raise SystemExit(f"oracle: cannot run {exe} to read its version: {r.stderr.strip()}")
    major, minor = r.stdout.split()
    return (int(major), int(minor))


def compiled_by(cc: str) -> list[str]:
    """The options of `snakehead build` and `run` for a test's --cc, whose `wasm` is another machine and no C++ compiler of this one."""
    return ["--target=wasm"] if cc in ("wasm", "emscripten") else ["--native", "--cc", cc]


def require_oracle(what: str, exe: str | None = None) -> None:
    """Stop the process (exit status 2) unless the CPython at [exe] (default: this one) is 3.14."""
    got = version_of(exe)
    if got == ORACLE:
        return
    path = exe or sys.executable
    want = ".".join(map(str, ORACLE))
    sys.stderr.write(
        f"{what}: CPython {want} is the oracle of Snakehead's tests, but {path} is CPython "
        f"{got[0]}.{got[1]}. Run it with a CPython {want} (for instance `uv python install {want}`, "
        f"then `uv run --python {want} python {what}`, or put a {want} first on PATH); it does not "
        f"compare with another version.\n")
    raise SystemExit(2)


if __name__ == "__main__":
    for e in sys.argv[1:] or [sys.executable]:
        print(e, "CPython %d.%d" % version_of(e))
        require_oracle("tests/oracle.py", e)
