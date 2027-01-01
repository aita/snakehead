# SPDX-License-Identifier: MIT
"""Instructions and simulated cache misses of whole programs, as a table that commits are compared by.

    python bench/instructions.py [--only NAME ...] [--ways dynamic typed bench] [--json FILE]
                                 [--against FILE] [--tree DIR]
    python bench/instructions.py --switch NAME ...     # what one mechanism costs at most
    python bench/instructions.py --write DIR           # the programs' sources, to edit
    python bench/instructions.py --edited DIR          # ... and the edited ones beside the suite's own

A time on a shared machine moves by a third; a count under callgrind by less than a hundredth, and by up to two in
Havlak, whose collector's steps are cut by the clock (--twice shows by how much). The programs are are-we-fast-yet's 14, without type hints ("dynamic") and with them ("typed"), as
bench/awfy/measure.py builds them, and the small ones of bench/ ("bench"), at small sizes. Each runs twice, once with
more work, and the difference is the figure, so a program's start does not count. are-we-fast-yet's check their own results.

The columns: instructions; the misses of a first-level data cache of 32 KB; and those of a cache of 1 MB behind it
(callgrind's "last level", which at these sizes would hold everything if it had a real one's size). The caches are the
same on every machine. callgrind's files stay in build/instructions/runs/, for callgrind_annotate, which
names the functions if the programs were built with --symbols (their links then take several times as long).

To compare two commits: --json FILE on each (--tree DIR measures another checkout), then --against the first's FILE.

A switch takes one mechanism out of the runtime and leaves everything else, so its figure is the most that work on the
mechanism can gain, and no option of the compiler's: the build is wrong for programs that need the mechanism. They are edits
of a copy of the runtime (EDITS), so what ships holds nothing of them; an edit whose text the runtime no longer has stops
the script.

    no-gc       no collection starts; the safe points still ask
    no-frames   no-gc, and no function links a frame of the shadow stack or stores into one: compare it with no-gc
    no-depth    no count of the recursion's depth and no test of the stack's room
    no-raised   no test for a pending exception after a call
    no-bounds   a list's index is not tested, and a negative one not counted from the end
    int-native  int = "native": ints of 64 bits that wrap
    all         all of them at once: what is left to C++ is no single test's

--cpp counts the suite's own C++ programs too (clang++ -O3 -flto, its files as they are but Havlak's one number) and says how many
times their instructions each program takes. Their ints have 32 bits, and std::array and std::vector test an index
where the suite writes at().

Needs dune, clang 18, lld, valgrind and, once, the network (bench/fetch.py). Linux.
"""
from __future__ import annotations

import argparse
import json
import math
import os
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "bench"), str(ROOT / "bench" / "awfy")]
import fetch  # noqa: E402
import measure as awfy  # noqa: E402

OUT = ROOT / "build" / "instructions"
EVENTS = ("instructions", "L1 misses", "1 MB misses")
CACHES = ["--cache-sim=yes", "--I1=32768,8,64", "--D1=32768,8,64", "--LL=1048576,16,64"]
TIMEOUT = 600   # (without its mechanism a program may not end)
ENV = os.environ | {"SNAKEHEAD_HASH_SEED": "0"}

# program: its inner count, and the iterations of the two runs
AWFY = {
    "Richards": (1, 1, 2), "DeltaBlue": (20, 1, 5), "Json": (1, 1, 3), "CD": (10, 1, 2), "Havlak": (1, 1, 2), "Bounce": (10, 1, 5),
    "List": (2, 1, 5), "Permute": (2, 1, 5), "Queens": (5, 1, 5), "Sieve": (10, 1, 5), "Storage": (1, 1, 5), "Towers": (1, 1, 5),
    "Mandelbrot": (30, 1, 5), "NBody": (1000, 1, 5),
}
# Havlak looks for the loops of its graph 50 times more: once more gives the same result.
HAVLAK = ("main(inner_iterations, 50, ", "main(inner_iterations, 1, ")
HAVLAK_CPP = ("inner_iterations, 50, 10", "inner_iterations, 1, 10")
LANGS = "tools/bench_drafts/langs/snakehead"
BENCH = {
    "fib": ("bench/dynamic/fib.py", ["12"], ["19"]), "loop": ("bench/dynamic/loop.py", ["2000"], ["52000"]),
    "lists": ("bench/dynamic/lists.py", ["3"], ["43"]), "floats": ("bench/dynamic/floats.py", ["2000"], ["52000"]),
    "attrs": ("bench/dynamic/attrs.py", ["2000"], ["52000"]), "nbody": (f"{LANGS}/nbody.py", ["100"], ["5100"]),
    "bintrees": (f"{LANGS}/bintrees.py", ["6"], ["11"]), "aobench": ("tests/corpus/aobench.py", ["8", "1"], ["24", "1"]),
    "words": ("bench/shadow_stack/words.py", ["1"], ["2"]), "interp": ("bench/shadow_stack/interp.py", ["10"], ["60"]),
}

GC = ("include/snakehead/gc/gc.hpp", "    s.due_at = at;\n    s.to_step = static_cast<std::int64_t>(n - at);\n",
      "    at = std::uint64_t{1} << 62;\n    s.due_at = at;\n    s.to_step = static_cast<std::int64_t>(n - at);\n")
GC_ARGUMENT = ("include/snakehead/gc/gc.hpp", "inline void set_step_at(State &s, std::uint64_t at) noexcept", "inline void set_step_at(State &s, [[maybe_unused]] std::uint64_t at) noexcept")
SHADOW = "include/snakehead/gc/shadow.hpp"
ERRORS = "include/snakehead/errors.hpp"
# switch: (file of runtime/, text that is there once, what stands in its place)
EDITS: dict[str, list[tuple[str, str, str]]] = {
    "no-gc": [GC, GC_ARGUMENT],
    "no-frames": [
        GC, GC_ARGUMENT,
        (SHADOW, "    {\n        c.shadow_frames = static_cast<Frame*>(this);\n    }\n    FrameOf(const FrameOf&)", "    {\n    }\n    FrameOf(const FrameOf&)"),
        (SHADOW, "~Unlink() { c.shadow_frames = prev; }", "~Unlink() {}"),
        (SHADOW, "    f.slot.set(v);\n    return std::forward<T>(v);", "    static_cast<void>(f);\n    return std::forward<T>(v);"),
        (SHADOW, "    if (r.past_small()) [[unlikely]]\n        f.slot.set(r);", "    static_cast<void>(f), static_cast<void>(r);"),
        (SHADOW, "SNAKEHEAD_INLINE void unroot(Held<K, S>& f) noexcept\n{\n    f.slot.clear();", "SNAKEHEAD_INLINE void unroot(Held<K, S>&) noexcept\n{"),
    ],
    "no-depth": [
        (ERRORS, "SNAKEHEAD_INLINE bool count_in(Context& c)\n{\n", "SNAKEHEAD_INLINE bool count_in(Context&) { return true; }\n[[nodiscard]] SNAKEHEAD_INLINE bool counted_in(Context& c)\n{\n"),
        (ERRORS, "SNAKEHEAD_INLINE void count_out(Context& c) { ++c.depth_left; }", "SNAKEHEAD_INLINE void count_out(Context&) {}"),
    ],
    "no-raised": [("include/snakehead/check.hpp", "#define SNK_CHECK(line) SNK_REQUIRE(!snakehead::raised(), line)", "#define SNK_CHECK(line) static_cast<void>(0)")],
    "no-bounds": [("include/snakehead/int.hpp", "bool placed(std::int64_t at, std::int64_t n, std::int64_t& i)\n{\n    i = at;\n",
                   "bool placed(std::int64_t at, [[maybe_unused]] std::int64_t n, std::int64_t& i)\n{\n    i = at;\n    if (true)\n        return true;\n")],
    "int-native": [],
}
EDITS["all"] = [e for s in ("no-frames", "no-depth", "no-raised", "no-bounds") for e in EDITS[s]]
NATIVE = ("int-native", "all")


class Failed(Exception):
    pass


def output(cmd: list[str], env: dict[str, str] = ENV) -> str:
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, errors="replace", cwd=ROOT, env=env, timeout=TIMEOUT)
    except subprocess.TimeoutExpired:
        raise Failed(f"more than {TIMEOUT} s") from None
    if r.returncode != 0:
        said = [x for x in (r.stdout + r.stderr).splitlines() if x.strip() and not x.startswith("==")]
        raise Failed(next((x for x in said if "error" in x.lower()), said[-1] if said else f"exit status {r.returncode}"))
    return r.stdout


def runtime(tree: Path, switch: str) -> Path:
    """The tree's runtime, or a copy with the switch's edits."""
    if not EDITS.get(switch):
        return tree / "runtime"
    copy = OUT / "runtimes" / switch
    shutil.rmtree(copy, ignore_errors=True)
    shutil.copytree(tree / "runtime", copy, ignore=shutil.ignore_patterns("tests", "bench", "__pycache__"))
    for file, old, new in EDITS[switch]:
        text = (copy / file).read_text(encoding="utf-8")
        if text.count(old) != 1:
            sys.exit(f"--switch {switch}: runtime/{file} does not hold once: {old.splitlines()[0]}")
        (copy / file).write_text(text.replace(old, new), encoding="utf-8")
    return copy


awfy.OUT = OUT   # (the sources: not those bench/awfy/measure.py is building)


def names(way: str, only: list[str]) -> list[str]:
    all_of = list(BENCH) if way == "bench" else [n for n in AWFY if way == "dynamic" or n in awfy.typed.programs()]
    return [n for n in all_of if not only or n in only]


def source(way: str, name: str) -> Path:
    if way == "bench":
        return ROOT / BENCH[name][0]
    main = awfy.Suite({}).dynamic_copy(name, "typed" if way == "typed" else "Snakehead")
    if name == "Havlak":
        text = main.with_name("havlak.py").read_text(encoding="utf-8")
        if text.count(HAVLAK[0]) != 1:
            sys.exit("havlak.py is not as this script expects it")
        main.with_name("havlak.py").write_text(text.replace(*HAVLAK), encoding="utf-8")
    return main


def cpp() -> Path:
    """The suite's C++ harness."""
    copy, exe = OUT / "source" / "cpp", OUT / "programs" / "cpp" / "harness"
    shutil.rmtree(copy, ignore_errors=True)
    shutil.copytree(awfy.python_files().parent / "C++" / "src", copy)
    text = (copy / "havlak.h").read_text(encoding="utf-8")
    if text.count(HAVLAK_CPP[0]) != 1:
        sys.exit("havlak.h is not as this script expects it")
    (copy / "havlak.h").write_text(text.replace(*HAVLAK_CPP), encoding="utf-8")
    exe.parent.mkdir(parents=True, exist_ok=True)
    output(["clang++", "-O3", "-flto", "-ffp-contract=off", "-std=c++17", *map(str, sorted(copy.rglob("*.cpp"))), "-o", str(exe)])
    return exe


def count(command: list[str], out: Path) -> list[int]:
    """What callgrind counted of one run: EVENTS."""
    out.parent.mkdir(parents=True, exist_ok=True)
    output(["valgrind", "--tool=callgrind", *CACHES, f"--callgrind-out-file={out}", *command])
    lines = out.read_text(encoding="utf-8", errors="replace").splitlines()
    events = next(x for x in lines if x.startswith("events:")).split()[1:]
    of = dict(zip(events, map(int, next(x for x in lines if x.startswith(("summary:", "totals:"))).split()[1:])))
    return [of["Ir"], of["D1mr"] + of["D1mw"], of["DLmr"] + of["DLmw"]]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--only", nargs="+", default=[], metavar="NAME", choices=[*AWFY, *BENCH])
    ap.add_argument("--ways", nargs="+", default=["dynamic", "typed", "bench"], choices=["dynamic", "typed", "bench"])
    ap.add_argument("--switch", nargs="+", default=[], metavar="NAME", choices=list(EDITS))
    ap.add_argument("--cpp", action="store_true", help="also the suite's C++ programs, and how many times their instructions each takes")
    ap.add_argument("--tree", type=Path, default=ROOT, help="the checkout whose compiler and runtime are measured (default: this one)")
    ap.add_argument("--json", type=Path, help="also write the figures here")
    ap.add_argument("--against", type=Path, help="figures of --json to compare with")
    ap.add_argument("--twice", action="store_true", help="count everything twice, and show how far the counts move")
    ap.add_argument("--symbols", action="store_true", help="build with debug information, for callgrind_annotate")
    ap.add_argument("--write", type=Path, metavar="DIR", help="write are-we-fast-yet's sources into DIR/WAY/NAME, and end")
    ap.add_argument("--edited", type=Path, metavar="DIR", help="also measure the programs of such a directory")
    a = ap.parse_args()
    programs = [(w, n) for w in a.ways for n in names(w, a.only)]
    if a.write:
        for w, n in programs:
            if w != "bench":
                shutil.copytree(source(w, n).parent, a.write / w / n)
        return 0
    tree = a.tree.resolve()
    compiler = fetch.Snakehead(tree, "Snakehead")
    runtimes = {s: runtime(tree, s) for s in a.switch}
    forms = ["", *a.switch, *(["edited"] if a.edited else []), *(["again"] if a.twice else []), *(["C++"] if a.cpp else [])]
    harness = cpp() if a.cpp else None
    got: dict[tuple[str, str, str], list[int]] = {}
    failed: dict[tuple[str, str, str], str] = {}

    def build(main: Path, form: str, out: Path) -> str:
        output(compiler.spelled([str(compiler.exe), "build", str(main), *(['--config=build.int="native"'] if form in NATIVE else []), "-X",
                f"runtime={runtimes.get(form, tree / 'runtime')}", "--cc", "clang", "--release", *([] if a.symbols else ['--config=profile.release.debug="none"']), "--build-dir", str(out)]), dict(os.environ))
        return str(next(out.glob(f"*-release/{main.stem}.exe")))

    def one(job: tuple[str, str, str]) -> None:
        way, name, form = job
        if form == "C++" and way == "bench":
            return
        try:
            main = a.edited / way / name / "harness.py" if form == "edited" else mains[way, name]
            if not main.exists():
                return
            exe = str(harness)
            if form != "C++":
                exe = build(main, form, OUT / "programs" / (form or "plain") / way / name)
            if way == "bench":
                runs, share = [[exe, *x] for x in BENCH[name][1:]], 1
            else:
                inner, few, many = AWFY[name]
                runs, share = [[exe, name, str(n), str(inner)] for n in (few, many)], many - few
            less, more = (count(r, OUT / "runs" / (form or "plain") / way / f"{name}.{i}") for i, r in enumerate(runs))
            got[job] = [(y - x) // share for x, y in zip(less, more)]
        except Failed as problem:
            failed[job] = str(problem)

    mains = {(w, n): source(w, n) for w, n in programs}
    jobs = [(w, n, f) for f in forms for w, n in programs]
    # (the first of each form alone: the runtime is compiled once)
    starts = [next(j for j in jobs if j[2] == f) for f in forms]
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        for s in starts:
            one(s)
        list(pool.map(one, [j for j in jobs if j not in starts]))

    print(f"{fetch.version(tree)}. {output(['clang++', '--version']).splitlines()[0]}, {output(['valgrind', '--version']).strip()}.")
    before = json.loads(a.against.read_text())["figures"] if a.against else {}
    if before:
        print(f"Against {json.loads(a.against.read_text())['version']}.")
    others = [*forms[1:], *(["against"] if before else [])]
    for w in a.ways:
        print(f"\n| {w} | " + " | ".join(EVENTS) + "".join(f" | {f}: " + " | ".join(("instructions", "L1", "1 MB")) for f in others) + " |")
        print("|---" + "|---:" * (len(EVENTS) * (1 + len(others))) + "|")
        logs: dict[tuple[str, int], list[float]] = {}
        for n in names(w, a.only):
            base = got.get((w, n, ""))
            row = [f"{x:,}" for x in base] if base else ["fails", "", ""]
            for f in others:
                # (a frame can go only where the collector does not run: against that)
                own = got.get((w, n, "no-gc")) if f == "no-frames" and "no-gc" in forms else base
                now, then = (base, before.get(w, {}).get(n)) if f == "against" else (got.get((w, n, f)), own)
                for k in range(len(EVENTS)):
                    if now and then and now[k] > 0 and then[k] > 0:
                        logs.setdefault((f, k), []).append(math.log(now[k] / then[k]))
                        # (a few hundred misses are the noise of where things lie)
                        row.append(f"{then[k] / now[k]:.2f}x" if f == "C++" and max(now[k], then[k]) >= 1000 else f"{100 * (now[k] / then[k] - 1):+.1f}%" if k == 0 or max(now[k], then[k]) >= 1000 else "·")
                    else:
                        row.append("fails" if (w, n, f) in failed and k == 0 else "")
            print(f"| {n} | " + " | ".join(row) + " |")
        if others:
            means = [f"{math.exp(-sum(logs[f, 0]) / len(logs[f, 0])):.2f}x" if f == "C++" and k == 0 and logs.get((f, 0)) else f"{100 * (math.exp(sum(x) / len(x)) - 1):+.1f}%" if k == 0 and (x := logs.get((f, k))) else "" for f in others for k in range(len(EVENTS))]
            print("| geometric mean" + " | " * len(EVENTS) + " | " + " | ".join(means) + " |")
    for (w, n, f), why in failed.items():
        print(f"\n{n}, {w}{', ' + f if f else ''}: {why}")
    if a.json:
        figures = {w: {n: got[w, n, ""] for n in names(w, a.only) if (w, n, "") in got} for w in a.ways}
        a.json.write_text(json.dumps({"version": fetch.version(tree), "events": EVENTS, "figures": figures}, indent=1) + "\n")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
