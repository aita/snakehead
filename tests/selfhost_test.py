# SPDX-License-Identifier: MIT
"""The port of the C++ printer to Snakehead (compiler/python/, docs/design/self-hosting.md) against the
OCaml one: for every program of the corpus (tests/corpus_test.py: tests/cases, tests/modules,
tests/cycles, tests/corpus, the hosts'...), in the header form and with --cxx-modules, `snakehead emit cpp`
writes the program's files and its C++ trees (-X dump-cpp-tree; with -X value-classes, so that ordinary classes held by
value are in them as `build` compiles them), the port prints the trees, and each
file, the source map included, must be byte for byte the same; so must the function digests. The
interface summaries (.snki) are not the printer's.

Each module's tree is printed by itself too (print_cpp.py --trees), with and without
splitting the member functions from their classes (a release build without link-time optimisation
does not), and compared with compiler/ocaml/tests/cpp_tree/replay.ml, which does the same with the OCaml
printer.

The effects pass (compiler/python/semantic/effects.py: which exceptions each function may raise, and whether a call
of it may fail) is run on every program's HIR as JSON (`snakehead emit hir`, docs/design/hir-json.md) and
compared with what the OCaml pass found, which the document holds.
The document is made with -X no-relations: the port has no prover, and the compiler's pass drops an exception that
relations between values prove away (docs/design/relations.md).

The VM's generator (compiler/python/vm/vmgen.py, docs/design/self-hosting-vm.md; all but the host glue is ported)
makes the images of the same documents: each must be byte for byte the one `snakehead build --vm -X from-hir`
writes, or the port says what it does not generate yet (tests/selfhost_vm_same.txt has the programs
whose images are the same: none may be lost; tests/selfhost_vm_behind.txt those where the port, which is no longer
changed with vmgen.ml, gives another image: no other may differ), and refuses the programs the compiler refuses.
The documents are the programs as written: both generate from them without the rewrites of the HIR (-X no-opt).

    python tests/selfhost_test.py                # the port under CPython
    python tests/selfhost_test.py --compiled     # and compiled by Snakehead (the release profile)
    python tests/selfhost_test.py --compiled --profile dev
    python tests/selfhost_test.py --keep DIR     # leave the trees and the files in DIR
    python tests/selfhost_test.py --update-same  # rewrite tests/selfhost_vm_same.txt, and with no image that
                                                 # differs tests/selfhost_vmgen_blob.txt: the vmgen.ml the port
                                                 # follows, whose diff to today's is what the port lacks

The port itself: `snakehead check` accepts it, its stub is current, and mypy --strict passes when
mypy is installed.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import corpus_test
import vm_image
from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
PORT = ROOT / "compiler" / "python"
FORMS = {"headers": "--config=build.cxx-modules=false", "modules": "--config=build.cxx-modules=true"}

# what `snakehead emit cpp --cxx-modules` rejects, by design: a host header that includes the runtime's
MODULES_REJECTED = {"meter", "host_values", "players", "motion", "cells", "presses", "shared_presses", "bounce", "troupe"}

# the programs with register= in their snakehead.toml, which the VM refuses: not of the program, whose HIR
# does not say it
REGISTERED = {"troupe", "roster"}


def run(cmd: list[str], **kw: object) -> subprocess.CompletedProcess[str]:
    env = {**os.environ, "PYTHONPATH": str(ROOT / "cpython-compat")}
    return subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", env=env, **kw)  # type: ignore[call-overload, no-any-return]


def in_parts(cmd: list[str], listed: Path) -> list[subprocess.CompletedProcess[str]]:
    """[cmd] on the lines of [listed], a list of files to work through: as many processes at once as there are processors, each with
    some of the lines. The port takes minutes for all of them, and one line's work needs no other's."""
    lines = listed.read_text(encoding="utf-8").splitlines(keepends=True)
    at_once = os.cpu_count() or 1
    n = min(4 * at_once, len(lines)) or 1   # (more parts than processors: some programs take a hundred times as long as others)
    parts = [listed.with_name(f"{listed.name}.{k}") for k in range(n)]
    for k, part in enumerate(parts):
        part.write_text("".join(lines[k::n]), encoding="utf-8")
    with ThreadPoolExecutor(at_once) as pool:
        return list(pool.map(lambda part: run([*cmd, str(part)], cwd=ROOT), parts))


def programs() -> list[tuple[str, str]]:
    """The corpus's programs, a file once."""
    seen: dict[str, str] = {}
    for name, _, file, _ in corpus_test.PROGRAMS:
        seen.setdefault(file, name)
    return [(name, file) for file, name in seen.items()]


def deep_tree(out: Path) -> tuple[str, str]:
    """A program whose trees are nested deeper than the default recursion limit: an if with 600
    elifs, and a sum of 400 terms."""
    chain = "".join(f"    {'elif' if i else 'if'} n == {i}:\n        return {i * 7}\n" for i in range(600))
    path = out / "deep.py"
    path.write_text(f"def pick(n: int) -> int:\n{chain}    return -1\n\n\ndef total(n: int) -> int:\n    return {' + '.join(['n'] * 400)}\n\n\n"
                    "if __name__ == \"__main__\":\n    print(pick(3), total(2))\n", encoding="utf-8")
    return ("deep", str(path))


def generate(snakehead: Path, out: Path, name: str, file: str, form: str) -> tuple[str, str]:
    """`snakehead emit cpp` of a program: its error, if any."""
    want = out / "want" / form / name
    want.mkdir(parents=True)
    r = run([str(snakehead), "emit", "cpp", "-X", "value-classes", FORMS[form], str(ROOT / file), "-o", str(want), "-X", f"dump-cpp-tree={out / f'{form}.{name}.json'}"])
    return (f"{form} {name}", "" if r.returncode == 0 else r.stderr.strip())


def differences(want: Path, got: Path) -> list[str]:
    """The files that are not the same in the two directories."""
    out = []
    # (a program's record for a host, PROGRAM_register.cpp, is of no module's tree: the port has none of it)
    names = {p.name for p in want.iterdir() if p.suffix != ".snki" and not p.name.endswith("_register.cpp")} | {p.name for p in got.iterdir()}
    for name in sorted(names):
        a, b = want / name, got / name
        if not a.exists() or not b.exists():
            out.append(f"{name}: only in {'got' if b.exists() else 'want'}")
        elif a.read_bytes() != b.read_bytes():
            la, lb = a.read_bytes().split(b"\n"), b.read_bytes().split(b"\n")
            k = next((i for i, (x, y) in enumerate(zip(la, lb)) if x != y), min(len(la), len(lb)))
            out.append(f"{name}:{k + 1}:\n  want {b''.join(la[k:k + 1])!r}\n  got  {b''.join(lb[k:k + 1])!r}")
    return out


def distinct(out: Path, jobs: list[tuple[str, str]]) -> list[tuple[str, str]]:
    """Those of [jobs] whose modules' trees no other before them has byte for byte: a program's are nearly always the same in the two forms,
    and what --trees makes of them (each split in every way, and the digests) depends on nothing else in the document."""
    seen: set[bytes] = set()
    first = []
    for form, name in jobs:
        text = (out / f"{form}.{name}.json").read_bytes()
        at = text.find(b'"mods":')
        trees = hashlib.sha256(text[max(at, 0):]).digest()
        if trees not in seen:
            seen.add(trees)
            first.append((form, name))
    return first


def compare(what: str, port: list[str], out: Path, jobs: list[tuple[str, str]], kind: str, options: list[str]) -> bool:
    """Run the port on every tree and compare its files (kind: want or trees) with the OCaml's."""
    listed = out / f"{what}.{kind}.list"
    dirs = {}
    lines = []
    for form, name in jobs:
        d = out / f"got.{what}.{kind}" / form / name
        d.mkdir(parents=True)
        dirs[form, name] = d
        lines.append(f"{out / f'{form}.{name}.json'} {d}\n")
    listed.write_text("".join(lines), encoding="utf-8")
    ran = in_parts([*port, *options], listed)
    for r in ran:
        if r.returncode != 0:
            # (digests that differ, or an exception: the files written are compared all the same)
            print(f"FAIL {what} {kind}: exit status {r.returncode}\n{r.stdout[-3000:]}{r.stderr[-3000:]}")
    failed = files = 0
    for (form, name), d in dirs.items():
        files += len(list(d.iterdir()))
        diffs = differences(out / kind / form / name, d)
        if diffs:
            failed += 1
            print(f"FAIL {what} {form} {name}: " + "\n".join(diffs))
    print(f"{what}, {kind}: {files} files of {len(jobs)} trees, {failed} trees differ; " + "; ".join(r.stdout.strip() for r in ran))
    return failed == 0 and all(r.returncode == 0 for r in ran)


# Two modules whose value structs need each other in no order C++ accepts (Cycle_unit.Order)
NO_ORDER = {
    "top.py": "import ma\n\n\ndef main() -> None:\n    ma.show()\n\n\nif __name__ == \"__main__\":\n    main()\n",
    "ma.py": """from __future__ import annotations

from dataclasses import dataclass

import mb


@dataclass(frozen=True)
class A1:
    b: mb.B1


@dataclass(frozen=True)
class A2:
    n: int


def show() -> None:
    print(A1(mb.B1(A2(1))).b.a.n)
""",
    "mb.py": """from __future__ import annotations

from dataclasses import dataclass

import ma


@dataclass(frozen=True)
class B1:
    a: ma.A2
""",
}


def no_order(snakehead: Path, ports: dict[str, list[str]], out: Path) -> bool:
    """The error of a cycle no order of definitions compiles: the port's text is the compiler's."""
    d = out / "no_order"
    d.mkdir()
    for name, text in NO_ORDER.items():
        (d / name).write_text(text, encoding="utf-8")
    r = run([str(snakehead), "emit", "cpp", str(d / "top.py"), "-o", str(d / "out"), "-X", f"dump-cpp-tree={d / 'tree.json'}"])
    message = r.stderr.partition(": error: ")[2].strip()
    if "in no order C++ accepts" not in message:
        print(f"FAIL no_order: snakehead emit cpp gave {r.stdout}{r.stderr}")
        return False
    (d / "list").write_text(f"{d / 'tree.json'} {d}\n", encoding="utf-8")
    ok = True
    for what, port in ports.items():
        r = run([*port, str(d / "list")], cwd=ROOT)
        same = r.stderr.strip().endswith("OrderError: " + message)
        ok &= same
        print(f"{what}, no_order: {'the same error' if same else 'FAIL ' + r.stdout + r.stderr}")
    return ok


# Programs of snakehead.ffi, whose HIR the effects pass reads as well (C calls some of their functions)
FFI = [(f"ffi_{p.stem}", f"tests/ffi/{p.name}") for p in sorted((ROOT / "tests" / "ffi").glob("*.py")) if not p.stem.endswith("_build")]

# A program whose claims hold only by what relations prove: none without them
BY_RELATIONS = {"relations_claims"}


def effects(snakehead: Path, ports: dict[str, list[str]], out: Path, corpus: list[tuple[str, str]]) -> bool:
    """The effects pass: each function's and method's raise set, in order, and fail flag."""
    d = out / "hir"
    d.mkdir()

    def write(program: tuple[str, str]) -> str:
        r = run([str(snakehead), "emit", "hir", "-X", "no-relations", str(ROOT / program[1]), "-o", str(d / f"{program[0]}.json")])
        return "" if r.returncode == 0 else f"FAIL snakehead emit hir {program[0]}: {r.stderr.strip()}"

    compared = [p for p in corpus + FFI if p[0] not in BY_RELATIONS]
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        errors = [e for e in pool.map(write, compared) if e]
    print("".join(f"{e}\n" for e in errors), end="")
    listed = d / "list"
    listed.write_text("".join(f"{p}\n" for p in sorted(d.glob("*.json"))), encoding="utf-8")
    ok = not errors and reader_keys(d)
    for what, port in ports.items():
        for r in in_parts(port, listed):
            ok &= r.returncode == 0
            print(f"{what}, effects: {r.stdout.strip()}{r.stderr.strip()}")
    return ok


# The keys of the HIR's records that the port's reader leaves out (compiler/python/hir/hir_json.py). No pass ported
# or next to be reads one: they are of the C++ back end, the checker, the pages of documentation and
# the claims' messages, or syntax as written.
UNREAD = {
    "classes": {"decorator_locs", "default_format_used", "default_str_used", "doc", "enum_members", "fields_done", "final_names",
                "host_export", "no_init", "only_its_attributes", "self_type"},
    "fields": {"factory_syntax", "metadata_syntax", "tags_syntax"},
    "enums": {"doc"},
    "functions": {"allocation", "doc"},
    "methods": {"doc"},
    "variables": set(),
    "constants": set(),
}


def reader_keys(hir: Path) -> bool:
    """Every key of a record is read by the port's reader or listed in UNREAD."""
    sys.path[:0] = [str(PORT), str(ROOT / "cpython-compat")]
    from base import json_value  # type: ignore[import-not-found, unused-ignore]
    from hir import hir_json  # type: ignore[import-not-found, unused-ignore]

    class Recorded(dict[str, object]):
        def __init__(self, values: dict[str, object]) -> None:
            super().__init__(values)
            self.read: set[str] = set()

        def __getitem__(self, key: str) -> object:
            self.read.add(key)
            return super().__getitem__(key)

    sys.setrecursionlimit(100_000)  # (deep_tree's)
    rows: dict[str, list[Recorded]] = {table: [] for table in UNREAD}
    for path in sorted(hir.glob("*.json")):
        doc = json_value.parse(path.read_text(encoding="utf-8"))
        for table, kept in rows.items():
            for row in doc.values[table].items:
                row.values = Recorded(row.values)
                kept.append(row.values)
        hir_json.read_document(doc)
    ok = True
    for table, kept in rows.items():
        unread = {k for row in kept for k in row} - {k for row in kept for k in row.read}
        if unread != UNREAD[table]:
            ok = False
            print(f"FAIL the reader's keys of {table}: not read {sorted(unread - UNREAD[table])}, read though listed {sorted(UNREAD[table] - unread)}")
    print(f"the reader's keys: {sum(map(len, rows.values()))} records")
    return ok


SAME = ROOT / "tests" / "selfhost_vm_same.txt"
BEHIND = ROOT / "tests" / "selfhost_vm_behind.txt"
# The version of vmgen.ml the port was last brought up to: its git blob
FOLLOWS = ROOT / "tests" / "selfhost_vmgen_blob.txt"
VMGEN = "compiler/ocaml/src/vm/vmgen.ml"


def vmgen_blob() -> str:
    r = run(["git", "hash-object", VMGEN], cwd=ROOT)
    return r.stdout.strip() if r.returncode == 0 else ""


def images(snakehead: Path, ports: dict[str, list[str]], out: Path, update: bool) -> bool:
    """The VM's generator, on the documents effects() wrote."""
    hir = out / "hir"

    def one_thread(doc: Path) -> bool:
        """The VM runs one: no program that imports threading, itself or through a module (concurrent.futures)."""
        return all(m["name"] != "threading" for m in json.loads(doc.read_text(encoding="utf-8"))["modules"])

    docs = sorted(d for d in hir.glob("*.json") if d.stem not in REGISTERED and one_thread(d))

    def write(doc: Path) -> bool:
        """The compiler's image, if it makes one."""
        r = run([str(snakehead), "build", "--vm", "-X", "no-opt", "-X", "host-glue", "-X", "from-hir", str(doc), "-o", str(doc.with_suffix(".want"))])
        if r.returncode != 0 and "not supported by the VM yet" not in r.stderr:
            print(f"FAIL snakehead build --vm {doc.stem}: {r.stderr.strip()}")
        return r.returncode == 0

    with ThreadPoolExecutor(os.cpu_count()) as pool:
        made = {doc.stem for doc, image in zip(docs, pool.map(write, docs)) if image}
    sys.path[:0] = [str(PORT)]
    from vm import vm_natives, vm_ops  # type: ignore[import-not-found, unused-ignore]

    ok = {k: v for k, v in vars(vm_ops).items() if k.isupper()} == {k: i for i, k in enumerate(vm_image.opcodes())}
    if not ok:
        print("FAIL compiler/python/vm/vm_ops.py is not runtime/vm/opcodes.def")
    # the natives' table, and the dynamic operations copied from the OCaml
    r = run([sys.executable, str(ROOT / "tools" / "natives.py"), "--check"])
    if r.returncode != 0:
        ok = False
        print(r.stdout + r.stderr[-1000:], end="")
    found = re.search(r"let ops =\s*List\.mapi \(fun i n -> \(n, i\)\)\s*\[(.*?)\]", (ROOT / "compiler" / "ocaml" / "src" / "semantic" / "dynamic.ml").read_text(encoding="utf-8"), flags=re.S)
    if not found or re.findall(r'"([^"]*)"', found.group(1)) != list(vm_natives.OPS):
        ok = False
        print("FAIL compiler/python/vm/vm_natives.py: OPS is not the list of compiler/ocaml/src/semantic/dynamic.ml")
    listed = set(SAME.read_text(encoding="utf-8").split())
    behind = set(BEHIND.read_text(encoding="utf-8").split())
    for what, port in ports.items():
        jobs = hir / f"images.{what}.list"
        jobs.write_text("".join(f"{d} {d.with_suffix('.' + what)}\n" for d in docs), encoding="utf-8")
        ran = in_parts(port, jobs)
        same: set[str] = set()
        differ = refused = 0
        others: set[str] = set()   # (where the port gives an image, and it is another than the compiler's)
        not_yet: Counter[str] = Counter()
        for line in (line for r in ran for line in r.stdout.splitlines()):
            kind, _, rest = line.partition(" ")
            path, _, why = rest.partition(" ")
            name = Path(path).stem
            if kind == "image":
                if name not in made:
                    error = "an image, where the compiler refuses the program"
                else:
                    doc = Path(path)
                    error = vm_image.difference(doc.with_suffix(".want").read_bytes(),
                                                bytes.fromhex(doc.with_suffix("." + what).read_text(encoding="utf-8")))
            elif kind == "unsupported":
                error = f"refused: {why}" if name in made else ""
                refused += error == ""
            elif kind == "not-ported":
                not_yet[why] += 1
                continue
            else:
                print(f"{what}: {line}")
                continue
            if error and kind == "image" and name in made and (update or name in behind):
                others.add(name)
            elif error:
                differ += 1
                print(f"FAIL {what}, the image of {name}: {error}")
            elif kind == "image":
                same.add(name)
        seen = len(same) + len(others) + differ + refused + not_yet.total()
        if update:
            SAME.write_text("".join(f"{name}\n" for name in sorted(same)), encoding="utf-8", newline="\n")
            listed = same
            BEHIND.write_text("".join(f"{name}\n" for name in sorted(others)), encoding="utf-8", newline="\n")
            behind = others
        lost = sorted(listed - same)
        if lost:
            print(f"FAIL {what}: no longer the same: {' '.join(lost)}")
        if same - listed:
            print(f"{what}: the same, and not in {SAME.name} (--update-same): {' '.join(sorted(same - listed))}")
        if behind & same:
            print(f"FAIL {what}: the same again, and in {BEHIND.name} (--update-same): {' '.join(sorted(behind & same))}")
        good = all(r.returncode == 0 for r in ran)
        if not good or seen != len(docs):
            print(f"FAIL {what}, images: exit status {[r.returncode for r in ran]}, {seen} of {len(docs)} programs\n" + "".join(r.stderr[-3000:] for r in ran))
        ok &= good and seen == len(docs) and differ == 0 and not lost and not behind & same
        print(f"{what}, images: {len(same)} the same, {not_yet.total()} not ported yet, {refused} refused by both, {len(others)} other than the compiler's, as {BEHIND.name} says, {differ} differ")
        if (differ or others) and vmgen_blob() not in ("", FOLLOWS.read_text(encoding="utf-8").strip()):
            print(f"  the port follows an earlier {VMGEN}: what changed since is\n"
                  f"    git diff {FOLLOWS.read_text(encoding='utf-8').strip()} {VMGEN}")
        if update and not differ and not others and vmgen_blob():
            FOLLOWS.write_text(vmgen_blob() + "\n", encoding="utf-8", newline="\n")
        print("  not yet: " + ", ".join(f"{n} {why}" for why, n in not_yet.most_common()))
    return ok


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--replay", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "tests" / "cpp_tree" / "replay.exe")
    ap.add_argument("--compiled", action="store_true", help="the port compiled by Snakehead as well")
    ap.add_argument("--profile", choices=["dev", "release"], default="release")
    ap.add_argument("--keep", type=Path, help="write the trees and the files here (an empty or new directory)")
    ap.add_argument("--update-same", action="store_true", help="write the programs whose images are the same to tests/selfhost_vm_same.txt, and the vmgen.ml the port follows")
    args = ap.parse_args()
    require_oracle("tests/selfhost_test.py")
    ok = True

    main_py = str(PORT / "print_cpp.py")
    effects_py = str(PORT / "check_effects.py")
    vmgen_py = str(PORT / "run_vmgen.py")
    for file in (main_py, effects_py, vmgen_py):
        r = run([str(args.snakehead), "check", '--config=lints.cpython-may-diff="off"', file])
        ok &= r.returncode == 0
        print(f"snakehead check: {r.stdout.strip()}{r.stderr.strip()}")
    r = run([str(args.snakehead), "stubgen", "--check", "--manifest-path", str(PORT / "snakehead.toml")])
    ok &= r.returncode == 0
    if r.returncode != 0:
        print(f"stale stub: {r.stdout}{r.stderr}")
    if importlib.util.find_spec("mypy") is None:
        print("mypy --strict: not run (mypy is not installed)")
    else:
        env = {**os.environ, "MYPYPATH": str(ROOT / "cpython-compat")}
        m = subprocess.run([sys.executable, "-m", "mypy", "--config-file", str(ROOT / "mypy.ini"), "--strict", "--no-incremental", "--explicit-package-bases",
                            *sorted(str(p.relative_to(PORT)) for p in PORT.rglob("*.py"))], cwd=PORT, env=env, capture_output=True, text=True)
        ok &= m.returncode == 0
        print(f"mypy --strict: {m.stdout.strip()}")

    with tempfile.TemporaryDirectory() as tmp:
        out = (args.keep or Path(tmp)).resolve()
        out.mkdir(parents=True, exist_ok=True)
        corpus = [*programs(), deep_tree(out)]
        start = time.perf_counter()
        with ThreadPoolExecutor(os.cpu_count()) as pool:
            tasks = [pool.submit(generate, args.snakehead.resolve(), out, name, file, form) for name, file in corpus for form in FORMS]
            errors = {k: e for k, e in (t.result() for t in tasks) if e}
        jobs = []
        rejected = 0
        for name, _ in corpus:
            for form in FORMS:
                e = errors.get(f"{form} {name}")
                if e is None:
                    jobs.append((form, name))
                elif (form == "headers" and name in corpus_test.MODULE_HOSTS and corpus_test.MODULE_HOST_ERROR in e) or (
                        form == "modules" and name in MODULES_REJECTED):
                    rejected += 1
                else:
                    ok = False
                    print(f"FAIL snakehead emit cpp {form} {name}: {e}")
        print(f"{len(jobs)} programs' trees ({rejected} rejected by design in one form) in {time.perf_counter() - start:.1f} s")
        ports = {"cpython": [sys.executable, main_py]}
        effects_ports = {"cpython": [sys.executable, effects_py]}
        vmgen_ports = {"cpython": [sys.executable, vmgen_py]}
        if args.compiled:
            build = ROOT / "build" / "compiler" / "python"
            for file, built in ((main_py, ports), (effects_py, effects_ports), (vmgen_py, vmgen_ports)):
                r = run([str(args.snakehead), "build", f"--profile={args.profile}", '--config=lints.cpython-may-diff="off"', "--build-dir", str(build), file], cwd=ROOT)
                if r.returncode != 0:
                    print(f"FAIL snakehead build: {r.stdout}{r.stderr}")
                    return 1
                built["compiled"] = [r.stdout.splitlines()[-1]]
        alone = distinct(out, jobs)
        for form, name in alone:
            (out / "trees" / form / name).mkdir(parents=True)
        listed = out / "replay.list"
        listed.write_text("".join(f"{out / f'{f}.{n}.json'} {out / 'trees' / f / n}\n" for f, n in alone), encoding="utf-8")
        for r in in_parts([str(args.replay)], listed):
            ok &= r.returncode == 0
            print(f"ocaml replay: {r.stdout.strip()}{r.stderr.strip()}")
        # (the digests are of the trees: compared once, with those of --trees)
        ok &= all([compare(what, port, out, of, kind, options)
                   for what, port in ports.items() for kind, of, options in (("want", jobs, ["--no-digests"]), ("trees", alone, ["--trees"]))])
        ok &= no_order(args.snakehead.resolve(), ports, out)
        ok &= effects(args.snakehead.resolve(), effects_ports, out, corpus)
        ok &= images(args.snakehead.resolve(), vmgen_ports, out, args.update_same)
    print("selfhost: the same output" if ok else "selfhost: FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
