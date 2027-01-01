# SPDX-License-Identifier: MIT
"""Which programs that import threading are built for one thread (compiler/ocaml/src/semantic/thread_vars.ml, find_alone).

    python tests/threads_alone_test.py [--snakehead PATH]

`snakehead check --report=rewrites` of a program for each way that a second thread may come to be, seen by the compiler or not, and
of ones that have none. Then a program that starts a thread in a build made for one, which no check of the compiler
allows (a macro asks for it here): it has to end with a fatal error, not run on. Needs the compiler, and clang++.
"""

from __future__ import annotations

import argparse
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

NONE = "nothing makes a second thread"
LOCK = "import threading\n\nLOCK = threading.Lock()\n"
CASES: dict[str, tuple[str, str]] = {
    "a lock alone": (NONE, LOCK),
    "the word in a comment, a text and a name": (NONE, LOCK + '# Thread\nprint("Thread")\nThreads = 1\n'),
    "the standard library's queue": (NONE, "import queue\n\nq: queue.Queue[int] = queue.Queue()\nq.put(1)\n"),
    "a Thread": ("a Thread is made in", "import threading\n\n\ndef f() -> None:\n    pass\n\n\nthreading.Thread(target=f).start()\n"),
    "under another name": ("a Thread is made in", "from threading import Thread as Worker\n\n\ndef f() -> None:\n    pass\n\n\nWorker(target=f).start()\n"),
    "in a function nobody calls": ("a Thread is made in", "import threading\n\n\ndef f() -> None:\n    threading.Thread().start()\n"),
    "a class below it": (
        "a Thread is made in",
        "import threading\n\n\nclass W(threading.Thread):\n    def run(self) -> None:\n        print(1)\n\n\nW().start()\n",
    ),
    "the class as a value": (
        "Thread",
        "import threading\n\n\nclass W(threading.Thread):\n    def run(self) -> None:\n        print(1)\n\n\n"
        "def go(c: type[W]) -> None:\n    c().start()\n\n\ngo(W)\n",
    ),
    "the class where a function is wanted": (
        "Thread",
        "import threading\nfrom collections.abc import Callable\n\n\nclass W(threading.Thread):\n    def run(self) -> None:\n        print(1)\n\n\n"
        "def go(make: Callable[[], W]) -> None:\n    make().start()\n\n\ngo(W)\n",
    ),
    "a method of threads kept in a dict": (
        "Thread",
        "import threading\nfrom collections.abc import Callable\n\nMAKE: dict[str, Callable[[], threading.Thread]] = {'a': threading.Thread}\nMAKE['a']().start()\n",
    ),
    "reflection": (
        "reflection in",
        LOCK + "from snakehead import reflect\n\n\nclass A:\n    def __init__(self) -> None:\n        self.n = 1\n\n\nprint(len(reflect.fields(A())))\n",
    ),
    "an executor": (
        "an executor is made in",
        LOCK + "from concurrent.futures import InterpreterPoolExecutor\n\n\ndef f(n: int) -> int:\n    return n\n\n\n"
        "with InterpreterPoolExecutor() as e:\n    print(e.submit(f, 1).result())\n",
    ),
    "a computed attribute's name": (
        "reflection in",
        LOCK + "from typing import Any\n\n\nclass A:\n    def __init__(self) -> None:\n        self.n = 1\n\n\n"
        "def f(a: A, name: str) -> Any:\n    return getattr(a, name)\n\n\nf(A(), 'n')\n",
    ),
}
STARTS = """import threading


def f() -> None:
    print("ran")


t = threading.Thread(target=f)
t.start()
t.join()
"""


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    args = ap.parse_args()
    failed = 0
    with tempfile.TemporaryDirectory() as tmp:
        for name, (want, text) in CASES.items():
            file = Path(tmp) / "program.py"
            file.write_text(text, encoding="utf-8")
            r = subprocess.run([args.snakehead, "check", "--report=rewrites", file], capture_output=True, text=True)
            said = [line for line in r.stdout.splitlines() if line.startswith("threads: ")][:1]
            if r.returncode != 0 or not said or want not in said[0] or (want != NONE and NONE in said[0]):
                failed += 1
                print(f"{name}: said {said or r.stderr}, not {want!r}")
        # (a C library may call back from a thread of its own)
        for f in ("crt.py", "crt_build.py"):
            text = (ROOT / "tests" / "ffi" / f).read_text(encoding="utf-8")
            (Path(tmp) / f).write_text(text.replace("\nfrom ", "\nimport threading\nfrom ", 1) if f == "crt.py" else text, encoding="utf-8")
        (Path(tmp) / "snakehead.toml").write_text('[ffi]\nbuild-files = ["crt_build.py"]\n', encoding="utf-8")
        r = subprocess.run([args.snakehead, "check", "--report=rewrites", Path(tmp) / "crt.py"], capture_output=True, text=True)
        if r.returncode != 0 or "a second thread may run: a call of the host function" not in r.stdout:
            failed += 1
            print(f"a C library: said {r.stdout.splitlines()[:2]}, {r.stderr}")
        (Path(tmp) / "snakehead.toml").unlink()
        file.write_text(STARTS, encoding="utf-8")
        out = Path(tmp) / "out"
        env = {**os.environ, "SNAKEHEAD_CLANG_FLAGS": "-DSNAKEHEAD_THREADS_ALONE"}
        r = subprocess.run([args.snakehead, "build", file, "--cc", "clang", "--build-dir", out], capture_output=True, text=True, env=env)
        if r.returncode != 0:
            raise SystemExit(f"the build failed:\n{r.stderr}")
        r = subprocess.run(sorted(out.glob("*/program.exe"))[:1], capture_output=True, text=True)
        if r.returncode == 0 or "a second thread starts in a program built for one" not in r.stderr or "ran" in r.stdout:
            failed += 1
            print(f"a thread started in a build for one: exit status {r.returncode}, {r.stdout!r}, {r.stderr!r}")
    print(f"{len(CASES) + 2 - failed} of {len(CASES) + 2} as they should be")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
