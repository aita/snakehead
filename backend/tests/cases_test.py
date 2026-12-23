# SPDX-License-Identifier: MIT
"""The hand-written modules of tests/cases: each says in comments what its calls do.

    ; run $f(1, 2.5) = 3        a call and its results
    ; out 5, 6                  what the call above wrote before it returned
    ; trap $f(1)                a call that traps
    ; undefined $f(1): WORDS    a call the interpreter stops, its report holding WORDS
    ; wrong: WORDS              the whole module is refused, with WORDS
    ; only wasm: WHY            the module is for this backend alone (or for `interp`)

Every module is read, verified, printed and read back; its calls run on the interpreter, and those
that are defined on each backend, whose outcome has to be the interpreter's.

    python tests/cases_test.py [--backend wasm|c] [NAME...]
"""

from __future__ import annotations

import argparse
import tempfile
from pathlib import Path

import harness
from harness import Call, HERE, interpret
from snkbe.ext import full_table
from snkbe.interp import Interpreter
from snkbe.ir import Module
from snkbe.layout import MirError
from snkbe.machine import Scalar, Undefined
from snkbe.parser import parse
from snkbe.printer import show_module
from snkbe.table import Table
from snkbe.ty import is_float
from snkbe.verify import verify


def read_call(module: Module, text: str) -> Call:
    text = text.strip().removeprefix("$")
    if text.startswith('"'):
        name, rest = text[1:].split('"', 1)
        rest = rest[1:]
    else:
        name, rest = text.split("(", 1)
    fn = module.function(name)
    assert fn is not None, name
    words = [x.strip() for x in rest.rsplit(")", 1)[0].split(",") if x.strip()]
    args: list[Scalar] = []
    for i in range(len(words)):
        args.append(float(words[i]) if is_float(fn.params[i].type) else int(words[i], 0))
    return Call(name, args)


def show_want(module: Module, name: str, text: str) -> str:
    fn = module.function(name)
    assert fn is not None
    words = [x.strip() for x in text.split(",") if x.strip()]
    out: list[str] = []
    for i in range(len(words)):
        out.append(harness.show(float(words[i]) if is_float(fn.results[i]) else int(words[i], 0)))
    return f"{name} = " + ", ".join(out)


def check(path: Path, table: Table) -> tuple[Module | None, list[Call], list[str], list[str]]:
    """Checks a case on the interpreter; its defined calls, their outcome, and the backends it is for."""
    text = path.read_text()
    notes = [x[1:].strip() for x in text.splitlines() if x.startswith(";")]
    wrong = [x.removeprefix("wrong:").strip() for x in notes if x.startswith("wrong:")]
    try:
        module = parse(text, table)
        verify(module, table)
    except MirError as e:
        if len(wrong) == 1 and wrong[0] in str(e):
            return None, [], [], []
        raise SystemExit(f"{path.name}: {e}") from None
    if wrong:
        raise SystemExit(f"{path.name}: accepted, but it should say: {wrong[0]}")
    printed = show_module(module, table)
    again = parse(printed, table)
    if show_module(again, table) != printed:
        raise SystemExit(f"{path.name}: its text form reads back as another module")
    calls: list[Call] = []
    want: list[str] = []
    for note in notes:
        kind, _, rest = note.partition(" ")
        if kind == "run":
            call, _, results = rest.partition(" = ")
            calls.append(read_call(module, call))
            want.append(show_want(module, calls[-1].name, results))
        elif kind == "out":
            want[-1:-1] = [
                "out " + harness.show(float(x) if "." in x or "nan" in x else int(x))
                for x in rest.split(", ")
            ]
        elif kind == "shade":
            want[-1:-1] = ["shade"]
        elif kind == "trap":
            calls.append(read_call(module, rest))
            want.append("trap")
        elif kind == "undefined":
            call, _, words = rest.partition(": ")
            one = read_call(module, call)
            try:
                it = Interpreter(module, table, harness.host_functions([]))
                got = it.run(one.name, one.args)
            except Undefined as e:
                if words not in str(e):
                    raise SystemExit(f"{path.name}: {call} reports: {e}\nnot: {words}") from None
            else:
                raise SystemExit(f"{path.name}: {call} is defined: {got}")
    have = interpret(again, table, calls)
    if have != want:
        raise SystemExit(f"{path.name}: the interpreter gives\n{have}\nnot\n{want}")
    only = [x.split()[1].rstrip(":") for x in notes if x.startswith("only ")]
    return module, calls, want, only if only else ["wasm", "c"]


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--backend", choices=["wasm", "c"], action="append")
    ap.add_argument("names", nargs="*")
    opts = ap.parse_args()
    backends = opts.backend or ["wasm", "c"]
    table = full_table()
    paths = sorted((HERE / "cases").glob("*.mir"))
    ready: dict[str, list[harness.Program]] = {"wasm": [], "c": [], "interp": []}
    for path in paths:
        if opts.names and path.stem not in opts.names:
            continue
        module, calls, want, compiled = check(path, table)
        for backend in compiled if module is not None else []:
            ready[backend].append(harness.Program(path.stem, path.read_text(), calls, want))
    print(f"interpreter: {len(opts.names) or len(paths)} modules as they say")
    with tempfile.TemporaryDirectory() as tmp:
        for backend in backends:
            bad = harness.compare(backend, ready[backend], table, Path(tmp))
            for line in bad:
                print(line)
            if bad:
                raise SystemExit(1)
            print(f"{backend}: {len(ready[backend])} modules agree with the interpreter")


if __name__ == "__main__":
    main()
