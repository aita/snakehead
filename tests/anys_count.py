# SPDX-License-Identifier: MIT
"""How many names of programs without type hints are Anys, and why: what to mend in the inference first.

    python tests/anys_count.py [--groups bench corpus cases dynamic] [--every N] [--only TEXT] [--json FILE]
                               [--compare FILE] [--examples N] [--list] [--snakehead PATH]

- bench: the benchmarks, as their scripts give them to Snakehead: bench/awfy, bench/pyperformance, bench/duum (fetched
  at the first run) and bench/dynamic
- corpus: tests/corpus and the demos of one file, the hints of functions and of what is assigned in them taken out, with --dynamic
- cases: tests/cases, so too, but those that are dynamic code already
- dynamic: the programs of the tests that are written as dynamic code

A name is a parameter, a result, a local, a field or a module variable without a hint; those of the standard library
are not counted. The compiler says of each that is an Any why it is one, and what the solver of the flow of types has for it
(SNAKEHEAD_ANYS_SHOW, semantic/anys_list.ml):

- one type: the solver has a type that a hint can say, and the name is an Any all the same
- several: it knows every type that the name holds, and no hint says them together
- anything: a value that it does not follow comes there
- nothing: no value was seen to come there

--every N takes each N-th program of a group, for a quick look. --compare says what changed since a file that --json wrote.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tests"))
import types_lost  # noqa: E402
from reuse_test import strip_hints  # noqa: E402

GROUPS = ("bench", "corpus", "cases", "dynamic")
COUNTS = re.compile(r"^(.*): (\d+) names without hints: (\d+) are Any .*?, (\d+) hold Any items$", re.M)
FIELDS = ("file", "line", "kind", "name", "type", "cause", "text", "hint", "set")
ROOT_CAUSE = re.compile(r"no type found: .*? (?:is an Any|holds Anys)(?:, and (\d+) more names? with it)?: (.*) \[untyped\]$", re.M)
Program = tuple[str, Path, list[str]]


def without_hints(paths: list[Path], into: Path) -> list[Program]:
    out = []
    for path in paths:
        text = path.read_text(encoding="utf-8")
        if types_lost.MARK.search(text[:2000]):
            continue
        try:
            text = strip_hints(text)
        except (SyntaxError, RecursionError):
            continue
        to = into / path.stem / path.name   # (beside nothing else: an import finds the library's module)
        to.parent.mkdir(parents=True, exist_ok=True)
        to.write_text(text, encoding="utf-8")
        out.append((path.stem, to, ["--dynamic"]))
    return out


def programs(group: str, into: Path) -> list[Program]:
    if group == "bench":
        own = sorted(p for p in (ROOT / "bench" / "dynamic").glob("*.py") if p.name not in ("measure.py", "ops.py"))
        return [*types_lost.suites(), *((f"dynamic {p.stem}", p, ["--dynamic"]) for p in own)]
    if group == "corpus":
        return without_hints(sorted([*(ROOT / "tests" / "corpus").glob("*.py"), *(ROOT / "demos").glob("*.py")]), into / group)
    if group == "cases":
        return without_hints(sorted((ROOT / "tests" / "cases").glob("*.py")), into / group)
    return types_lost.corpus()


def look(snakehead: Path, program: Program) -> dict[str, object]:
    """{} where the program is refused."""
    _, path, options = program
    try:
        r = subprocess.run([str(snakehead), "check", "--no-ast-compare", "--show-inferred", "--untyped-warnings=warn", *options, path.name], capture_output=True,
                           text=True, encoding="utf-8", errors="replace", cwd=path.parent, timeout=120, env={**os.environ, "SNAKEHEAD_ANYS_SHOW": "1"})
    except subprocess.TimeoutExpired:
        return {}
    if r.returncode != 0:
        return {}
    counted = [(int(n), int(a), int(i)) for f, n, a, i in COUNTS.findall(r.stdout) if "stdlib" not in Path(f).parts]
    anys = [dict(zip(FIELDS, x.split("\t")[1:])) for x in r.stderr.splitlines() if x.startswith("ANY\t")]
    # (the names that take their Any from one place: the compiler's warnings of the tag `untyped`)
    roots = [(1 + int(more or 0), why) for more, why in ROOT_CAUSE.findall(r.stdout + r.stderr)]
    return {"names": sum(n for n, _, _ in counted), "anys": [a for a in anys if a["type"] == "Any"], "holding": sum(i for _, _, i in counted), "roots": roots}


def solver(a: dict[str, str]) -> str:
    if a["set"] == "not solved":
        return "not solved"
    if a["hint"]:
        return "one type"
    if a["set"] in ("not reached", ""):
        return "nothing"
    return "anything" if a["set"] == "*" else "several"


def words(text: str) -> str:
    """An error's text without its place and the types and names in it."""
    text = re.sub(r"^\S*:\d+:\d+: ", "", text)
    text = types_lost.kind(re.sub(r"\(.*\)", "()", text))
    text = re.sub(r"expected .*?, got .*", "expected T, got U", text)
    text = re.sub(r"(for parameter|of type|module|parameter|operator|variable|class|type of|between|result of|signature for|method|attribute|field) [^\s,;:]+", r"\1 x", text)
    text = re.sub(r"\b\w+(\.\w+)+\b", "x.y", text)
    text = re.sub(r"\b(list|dict|set|tuple|Callable)\[.*\]", r"\1[...]", text)
    return re.sub(r"\b\w+ may be unbound", "x may be unbound", re.sub(r"\?fn:\S+", "a function", text))[:110]


def root(why: str) -> str:
    """The place that names take their Any from, by its kind."""
    if value := re.match(r"(?:on line \d+|at \S+:\d+), (what|the items of) `(.*)` (?:gives has|have)", why):
        text = value[2]
        call = re.search(r"([\w.]*)\((?:[^()]|\([^()]*\))*(?:\)|\.\.\.)$", text)
        if value[1] != "what":
            return "the items of a display have no one type"
        return "what a call gives: " + (call[1].rpartition(".")[1] + call[1].rpartition(".")[2] if call else "") + "()" if call else (
            "a name's value" if re.fullmatch(r"\w+", text) else "a field's value" if re.fullmatch(r"[\w.]+", text)
            else "an item" if text.endswith("]") and not text.startswith("[") else "an expression")
    if re.match(r"\S+ is called where the compiler does not see", why):
        return "a function called where the compiler does not see what it is given"
    return words(re.sub(r"^(on line \d+|at \S+:\d+|in the program), ", "", why))


def cause(a: dict[str, str]) -> str:
    """Why a name is an Any, without the place, the types and the names in an error's text."""
    kind = a["cause"].removeprefix("follows ")
    if kind == "value":
        return "what it is given is an Any"
    if kind == "every":
        return "every name of the program is"
    if kind == "error":
        return "error: " + words(a["text"])
    return kind if kind != "reached" else "reached by an operation on an Any: " + re.sub(r"\.\w+$", "", a["text"]).replace("_", " ")


def table(rows: list[tuple[str, ...]], head: tuple[str, ...]) -> None:
    print("| " + " | ".join(head) + " |\n|---" + "|---:" * (len(head) - 1) + "|")
    for r in rows:
        print("| " + " | ".join(x.replace("|", "\\|") for x in r) + " |")
    print()


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=types_lost.SNAKEHEAD)
    ap.add_argument("--groups", nargs="+", choices=GROUPS, default=list(GROUPS))
    ap.add_argument("--every", type=int, default=1)
    ap.add_argument("--only", help="only programs whose name holds this")
    ap.add_argument("--json", type=Path)
    ap.add_argument("--compare", type=Path)
    ap.add_argument("--examples", type=int, default=0, help="so many names of each cause")
    ap.add_argument("--list", action="store_true", help="every Any")
    a = ap.parse_args()
    with tempfile.TemporaryDirectory() as t:
        todo = [(g, p) for g in a.groups for p in programs(g, Path(t))[::a.every if g != "bench" else 1] if a.only is None or a.only in p[0]]
        # (the long ones first, so that the last to run is a short one)
        todo.sort(key=lambda x: (x[0] != "bench", -x[1][1].stat().st_size))
        with ThreadPoolExecutor(os.cpu_count()) as pool:
            found = list(pool.map(lambda x: look(a.snakehead.resolve(), x[1]), todo))
    result = {f"{g}: {p[0]}": f for (g, p), f in zip(todo, found)}
    if a.json:
        a.json.write_text(json.dumps(result), encoding="utf-8")
    before = json.loads(a.compare.read_text(encoding="utf-8")) if a.compare else {}

    def sums(of: dict[str, dict], g: str) -> tuple[int, int, int, int, int]:
        mine = [f for k, f in of.items() if k in result and k.startswith(g + ": ")]
        ok = [f for f in mine if f]
        return (len(ok), len(mine) - len(ok), sum(f["names"] for f in ok), sum(len(f["anys"]) for f in ok), sum(f["holding"] for f in ok))
    rows = []
    for g in a.groups:
        now = sums(result, g)
        was = sums(before, g) if before else now
        rows.append((g, *(str(n) if w == n else f"{w} -> {n}" for w, n in zip(was, now)), f"{100 * now[3] / max(1, now[2]):.1f}%"))
    table(rows, ("programs", "compiled", "refused", "names without hints", "Anys", "hold Any items", "share"))
    by: dict[str, Counter[str]] = defaultdict(Counter)
    examples: dict[str, list[str]] = defaultdict(list)
    for k, f in result.items():
        for x in f.get("anys", []):   # type: ignore[attr-defined]
            c = cause(x)
            by[c][solver(x)] += 1
            by[c]["all"] += 1
            by["all"][solver(x)] += 1
            by["all"]["all"] += 1
            examples[c].append(f"{k} {x['file']}:{x['line']} {x['kind']} {x['name']}: {x['hint'] or x['set']} | {x['text']}")
            if a.list:
                print("\t".join((k, *x.values())))
    kinds = ("all", "one type", "several", "anything", "nothing", "not solved")
    table([(c, *(str(n[s]) for s in kinds)) for c, n in sorted(by.items(), key=lambda x: -x[1]["all"])[:45]], ("why", *kinds))
    from_: Counter[str] = Counter()
    places: Counter[str] = Counter()
    from_examples: dict[str, list[str]] = defaultdict(list)
    for k, f in result.items():
        for n, why in f.get("roots", []):   # type: ignore[attr-defined]
            from_[root(why)] += n
            places[root(why)] += 1
            from_examples[root(why)].append(f"{k}: {n}: {why}")
    table([(c, str(n), str(places[c])) for c, n in from_.most_common(45)], ("where the Anys come from", "names", "places"))
    if a.examples:
        for c, _ in from_.most_common(45):
            print(f"{c}")
            for x in sorted(from_examples[c], key=lambda x: -int(x.split(": ")[2]))[:a.examples]:
                print("    " + x[:330])
        for c, xs in sorted(examples.items(), key=lambda x: -len(x[1])):
            print(f"{c}")
            for x in xs[:: max(1, len(xs) // a.examples)][:a.examples]:
                print("    " + x[:330])
    if before:
        changed = [(k, len(before[k]["anys"]), len(f["anys"])) for k, f in result.items() if f and before.get(k) and len(before[k]["anys"]) != len(f["anys"])]   # type: ignore[arg-type]
        table([(k, str(w), str(n)) for k, w, n in sorted(changed, key=lambda x: x[2] - x[1])], ("program", "before", "now"))
        for k, f in result.items():
            if k in before and bool(before[k]) != bool(f):
                print(f"{k}: {'compiles now' if f else 'IS REFUSED NOW'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
