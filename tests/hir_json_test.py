# SPDX-License-Identifier: MIT
"""The HIR as JSON (docs/design/hir-json.md): what `snakehead emit hir` writes, read back.

    python tests/hir_json_test.py [--snakehead PATH] [-j N] [NAME ...]

For every program of the corpus test (tests/corpus, tests/cases, tests/modules, tests/cycles, the
dynamic code of tests/vm/cases, the host API tests...; or those named), each step a process of
its own, so that nothing of the program is left but the file:

- `snakehead emit hir` twice: the same bytes, which Python's json reads as well;
- `snakehead emit hir -X from-hir`: the file read and written again, the same bytes;
- `snakehead emit hir -X from-hir -X analyse`: the same bytes, so the analyses find the same facts on
  the program read back;
- `snakehead emit cpp -X from-hir`, in the header form and with --cxx-modules: the same files, byte for byte, as
  `snakehead emit cpp` writes from the source, or the same error;
- `snakehead build --vm -X from-hir`: the same image for the register VM, or the same error.

Then, of the format itself: every node and key the writer has is in the specification and every
node is read by the reader (compiler/ocaml/tests/hirjson tests that each constructor of the HIR is written
and read), the graph is as the specification says (every index in its table, a type after the
types it names), and files the reader must refuse get its error.
"""
from __future__ import annotations

import argparse
import concurrent.futures
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

import shard

ROOT = Path(__file__).resolve().parent.parent
SPEC = ROOT / "docs" / "design" / "hir-json.md"
CODEC = ROOT / "compiler" / "ocaml" / "src" / "hirjson"

# keys that hold an index (or a list of them), by the table they index
REFS = {
    "types": {"type", "result", "type_args", "yields", "of", "item", "items", "key", "value", "sends", "returns", "params", "members", "base"},
}
TABLES = ["types", "builtins", "classes", "enums", "fields", "functions", "methods", "variables", "constants"]


def programs() -> list[str]:
    sys.path.insert(0, str(ROOT / "tests"))
    import corpus_test

    return sorted({source for _, _, source, _ in corpus_test.PROGRAMS})


def run(*cmd: str) -> tuple[int, bytes, bytes]:
    r = subprocess.run(cmd, capture_output=True, cwd=ROOT, stdin=subprocess.DEVNULL)
    return r.returncode, r.stdout, r.stderr


def types_in_order(program: dict) -> str | None:
    """The specification's promise on the types: an entry names entries before it only."""
    for i, t in enumerate(program["types"]):
        named = []
        for k, v in t.items():
            if k in REFS["types"] and not (t["k"] == "literal" and k == "values"):
                named += v if isinstance(v, list) else [v]
        if any(not isinstance(n, int) or not 0 <= n < i for n in named):
            return f"types[{i}] names a type that is not before it: {t}"
    return None


def check(snakehead: str, source: str) -> list[str]:
    failures = []
    with tempfile.TemporaryDirectory() as tmp:
        path = os.path.join(tmp, "p.json")
        code, out, err = run(snakehead, "emit", "hir", source, "-o", path)
        if code != 0:
            return [f"{source}: snakehead emit hir failed: {err.decode()}"]
        text = Path(path).read_bytes()
        if run(snakehead, "emit", "hir", source)[1] != text:
            failures.append(f"{source}: two runs of snakehead emit hir differ")
        program = json.loads(text)
        wrong = types_in_order(program)
        if wrong:
            failures.append(f"{source}: {wrong}")
        for options in ([], ["-X", "analyse"]):
            code, out, err = run(snakehead, "emit", "hir", "-X", "from-hir", path, *options)
            if out != text:
                failures.append(f"{source}: {' '.join(['hir -X from-hir', *options])} differs: {err.decode()[:500]}")
        for command in (["emit", "cpp", "--config=build.cxx-modules=false"], ["emit", "cpp", "--config=build.cxx-modules=true"], ["build", "--vm", "-X", "host-glue"]):
            dirs = [Path(tmp, " ".join(command) + side) for side in (" source", " json")]
            results = []
            of, its_hir = source, path
            if command[0] == "build" and Path(source).is_file() and re.search(r"\b__file__\b", Path(source).read_text(encoding="utf-8")):
                # an image is built to be moved and finds __file__ when it runs, which the HIR of emit, a program
                # in its source tree, has as this machine's path: compared with a text in its place
                copy = Path(tmp, "without_file")
                shutil.copytree(Path(source).parent, copy, ignore=shutil.ignore_patterns("__pycache__", "build"))
                moved = copy / Path(source).name
                moved.write_text(re.sub(r"\b__file__\b", '"file.py"', moved.read_text(encoding="utf-8")), encoding="utf-8")
                of, its_hir = str(moved), os.path.join(tmp, "without_file.json")
                code, out, err = run(snakehead, "emit", "hir", of, "-o", its_hir)
                if code != 0:
                    failures.append(f"{source}: snakehead emit hir failed without __file__: {err.decode()}")
                    continue
            for d, program_ in zip(dirs, ([of], ["-X", "from-hir", its_hir])):
                d.mkdir()
                results.append(run(snakehead, *command, *program_, "-o", str(d if command[0] == "emit" else d / "p.shbc")))
            what = f"{source}: {' '.join(command)}"
            # the warnings are of the check: a program read back gives none again
            errors = [sorted(ln for ln in r[2].decode().splitlines() if "error:" in ln) for r in results]
            if results[0][0] != results[1][0] or errors[0] != errors[1]:
                failures.append(f"{what}: exit {results[0][0]}, {errors[0]} from the source; {results[1][0]}, {errors[1]} from its HIR")
                continue
            files = [{f.name: f.read_bytes() for f in d.iterdir()} for d in dirs]
            if not files[0] and results[0][0] == 0:
                failures.append(f"{what} wrote nothing")
            failures += [f"{what}: {f} differs" for f in sorted(files[0].keys() | files[1].keys()) if files[0].get(f) != files[1].get(f)]
    return failures


def specification() -> list[str]:
    """The names in the writer against the specification and the reader."""
    writer = (CODEC / "write.ml").read_text(encoding="utf-8")
    reader = (CODEC / "read.ml").read_text(encoding="utf-8")
    names = (CODEC / "format.ml").read_text(encoding="utf-8")
    spec = set(re.findall(r"`([a-z_0-9]+)`", SPEC.read_text(encoding="utf-8")))
    nodes = set(re.findall(r'\b(?:node|op|of_) "([a-z_0-9]+)"', writer))
    keys = set(re.findall(r'\("([a-z_0-9]+)", ', writer)) | set(re.findall(r'\bkey (?:true|false) "([a-z_]+)"', writer))
    values = set(re.findall(r'-> "([a-z_0-9]+)"', names))
    failures = [f"{SPEC.name} has no `{n}`, which the writer writes" for n in sorted((nodes | keys | values) - spec)]
    failures += [f"the reader has no node {n!r}" for n in sorted(nodes) if f'"{n}" ->' not in reader]
    if len(nodes) < 100 or len(keys) < 100:
        failures.append("this test no longer finds the writer's names")
    return failures


def refused(snakehead: str) -> list[str]:
    """Files the reader must refuse, each with its error."""
    failures = []
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp, "p.json")
        code, out, _ = run(snakehead, "emit", "hir", "tests/cases/locals.py")
        good = json.loads(out)

        def expect(change, message: str) -> None:
            bad = json.loads(out)
            change(bad)
            path.write_text(json.dumps(bad), encoding="utf-8")
            code, _, err = run(snakehead, "emit", "hir", "-X", "from-hir", str(path))
            if code != 1 or not err.decode().startswith("snakehead: error: ") or message not in err.decode():
                failures.append(f"a file that must be refused ({message}): exit {code}, {err.decode()[:300]!r}")

        def self_typed(p: dict) -> None:
            p["types"].append({"k": "list", "item": len(p["types"])})

        expect(lambda p: p.update(version=good["version"] + 1), "this compiler reads version")
        expect(lambda p: p.pop("format"), "not a program's HIR")
        expect(lambda p: p.pop("types"), 'no key "types"')
        expect(lambda p: p.update(extra=1), 'unknown key "extra"')
        expect(lambda p: p["functions"][0].update(extra=1), 'functions[0]: unknown key "extra"')
        expect(lambda p: p["functions"][0]["body"][0].update(k="no_such"), '"no_such" is no statement')
        expect(lambda p: p["variables"][0].update(type=10**6), "types has no entry 1000000")
        expect(lambda p: p["variables"][0].update(id="1"), "expected an integer, not a string")
        expect(self_typed, "is part of its own definition")
        path.write_text("{", encoding="utf-8")
        if b"not JSON" not in run(snakehead, "emit", "hir", "-X", "from-hir", str(path))[2]:
            failures.append("a file that is not JSON: no error that says so")
        # another writer's spacing and order of keys do not matter
        path.write_text(json.dumps(good, indent=1, sort_keys=True, ensure_ascii=True), encoding="utf-8")
        if run(snakehead, "emit", "hir", "-X", "from-hir", str(path))[1] != out:
            failures.append("the same program in another JSON writer's text reads as another program")
    return failures


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 1)
    shard.add_option(ap)
    ap.add_argument("names", nargs="*", help="only the programs whose path holds one of these")
    args = ap.parse_args()
    sources = [s for s in programs() if not args.names or any(n in s for n in args.names)]
    sources = args.shard.of(sources)
    failures = specification() + refused(str(args.snakehead)) if args.shard.k == 1 else []
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        for found in pool.map(lambda s: check(str(args.snakehead), s), sources):
            failures += found
    for f in failures:
        print("FAIL " + f)
    print(f"{len(sources)} programs written, read back and lowered: " + (f"{len(failures)} failures" if failures else "all equal"))
    return 1 if failures or not sources else 0


if __name__ == "__main__":
    sys.exit(main())
