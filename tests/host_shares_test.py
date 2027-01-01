# SPDX-License-Identifier: MIT
"""shares = true in [host]: what a host has to say before threads of its own use a program's objects (docs/hosts.md); and
enters = true in [host], which one says that breaks its word (tests/hosts/enters, whose right use tests/corpus_test.py runs).

    python tests/host_shares_test.py [--snakehead PATH]

tests/hosts/shares, built once for each thing its host may do, with the word in the project file and without it:
Handle::share() that does not compile, begin_sharing() and a second thread that end with a fatal error which names the
word, and the program with it, used by two threads. And a unit compiled for another way of threads than the
runtime does not link (lock.hpp's names). Needs the compiler, and clang++.
"""

from __future__ import annotations

import argparse
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HOST = ROOT / "tests" / "hosts" / "shares"
ENTERS = ROOT / "tests" / "hosts" / "enters"
WORD = 'shares = true in [host]'

# the host's macro, the word said or not: how far it comes ("build": the build's error), and a text it has to give
CASES: dict[str, tuple[str, bool, str, list[str]]] = {
    "one thread": ("ONE", False, "runs", ["1000 ['first']"]),
    "share(), not said": ("SHARES", False, "build", ["Handle::share()", WORD]),
    "share(), said": ("SHARES", True, "runs", ["2000 ['first', 'other']"]),
    "a Lock of a thread that was stopped": ("HOLDS", True, "runs", ["2000 ['first', 'waits']"]),
    "begin_sharing(), not said": ("BEGINS", False, "ends", ["begin_sharing()", WORD]),
    "begin_sharing(), said": ("BEGINS", True, "runs", ["1000 ['first']"]),
    "a second thread, not said": ("ENTERS", False, "ends", ["a second thread enters", WORD]),
}

# how a unit may be compiled: its macros, and the names that it asks the runtime for
WAYS: dict[str, tuple[list[str], list[str]]] = {
    "no threading": ([], ["snakehead_program_does_not_import_threading"]),
    "atomic": (["SNAKEHEAD_THREADS"], ["snakehead_option_threads_atomic", "snakehead_build_with_host_shares"]),
    "atomic, the host keeps": (["SNAKEHEAD_THREADS", "SNAKEHEAD_HOST_KEEPS"], ["snakehead_option_threads_atomic", "snakehead_build_without_host_shares"]),
    "racy": (["SNAKEHEAD_THREADS", "SNAKEHEAD_THREADS_RACY"], ["snakehead_option_threads_racy", "snakehead_build_with_host_shares"]),
    "alone": (
        ["SNAKEHEAD_THREADS", "SNAKEHEAD_THREADS_RACY", "SNAKEHEAD_THREADS_ALONE", "SNAKEHEAD_HOST_KEEPS"],
        ["snakehead_program_imports_threading_and_starts_no_thread", "snakehead_build_without_host_shares"],
    ),
}


def linked(tmp: Path) -> list[str]:
    """Each way's unit with each way's runtime, which is its names alone: what does not end as it should."""
    (tmp / "host.cpp").write_text('#include "snakehead/snakehead.hpp"\nint main() { return 0; }\n', encoding="utf-8")
    ways = list(WAYS.values())

    def compiled(i: int) -> None:
        macros, names = ways[i]
        (tmp / f"runtime{i}.cpp").write_text("".join(f'extern "C" const char {n} = 0;\n' for n in [*names, "snakehead_int_is_of_any_size"]), encoding="utf-8")
        flags = ["-std=c++20", "-fno-exceptions", "-fno-rtti", "-DSNAKEHEAD_NO_MODULES", *(f"-D{m}" for m in macros), f"-I{ROOT / 'runtime' / 'include'}"]
        subprocess.run(["clang++", *flags, "-c", str(tmp / "host.cpp"), "-o", str(tmp / f"host{i}.o")], check=True, capture_output=True)

    def link(pair: tuple[int, int]) -> str | None:
        h, r = pair
        done = subprocess.run(
            ["clang++", str(tmp / f"host{h}.o"), str(tmp / f"runtime{r}.cpp"), "-Wl,--gc-sections", "-o", str(tmp / f"linked{h}_{r}")], capture_output=True, text=True
        )
        lacks = [n for n in ways[h][1] if n not in ways[r][1]]
        said = [n for n in ways[h][1] if n in done.stderr]
        return None if said == lacks else f"a unit of {ways[h]} with a runtime of {ways[r]}: {done.stderr[-600:]}"

    with ThreadPoolExecutor(max(1, (os.cpu_count() or 2) // 2)) as pool:
        list(pool.map(compiled, range(len(ways))))
        return [w for w in pool.map(link, [(h, r) for h in range(len(ways)) for r in range(len(ways))]) if w is not None]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--snakehead", default=str(ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"))
    a = ap.parse_args()

    def one(case: tuple[str, tuple[str, bool, str, list[str]]]) -> str | None:
        name, (macro, said, how, texts) = case
        with tempfile.TemporaryDirectory() as tmp:
            project = Path(tmp) / "snakehead.toml"
            project.write_text(
                f"[host]\nmain = '{HOST / 'shares_run.cpp'}'\ndefines = ['{macro}']\n{'shares = true' if said else ''}\n", encoding="utf-8"
            )
            b = subprocess.run(
                [a.snakehead, "build", str(HOST / "shares.py"), "--manifest-path", str(project), "--config=build.cxx-modules=true", "--build-dir", tmp], capture_output=True, text=True
            )
            if b.returncode != 0:
                came, text = "build", b.stdout + b.stderr
            else:
                r = subprocess.run([b.stdout.splitlines()[-1]], capture_output=True, text=True, timeout=120)
                came, text = "runs" if r.returncode == 0 else "ends", r.stdout + r.stderr
        if came == how and all(t in text for t in texts):
            return None
        return f"{name}: {came}, expected {how} with {texts}:\n{text[-1500:]}"

    def outside() -> str | None:
        with tempfile.TemporaryDirectory() as tmp:
            project = Path(tmp) / "snakehead.toml"
            project.write_text(f"[host]\nmain = '{ENTERS / 'enters_run.cpp'}'\ndefines = ['OUTSIDE']\nenters = true\n", encoding="utf-8")
            b = subprocess.run([a.snakehead, "build", str(ENTERS / "enters.py"), "--manifest-path", str(project), "--config=build.cxx-modules=true", "--build-dir", tmp], capture_output=True, text=True)
            if b.returncode != 0:
                return f"outside its entries: not built\n{b.stderr[-1500:]}"
            r = subprocess.run([b.stdout.splitlines()[-1]], capture_output=True, text=True, timeout=120)
        return None if r.returncode != 0 and "enters = true in [host] uses a list outside its entries" in r.stderr else f"outside its entries: exit {r.returncode}\n{r.stderr[-1500:]}"

    with ThreadPoolExecutor(max(1, (os.cpu_count() or 2) // 2)) as pool:
        broken = pool.submit(outside)
        wrong = [w for w in [*pool.map(one, CASES.items()), broken.result()] if w is not None]
    print("\n".join([*wrong, f"{len(CASES) + 1 - len(wrong)} of {len(CASES) + 1} as they should be"]))
    if sys.platform == "linux":
        with tempfile.TemporaryDirectory() as tmp:
            mixed = linked(Path(tmp))
        print("\n".join(mixed) or f"{len(WAYS)} ways of threads: none links with another's runtime")
        wrong += mixed
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
