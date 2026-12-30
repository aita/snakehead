# SPDX-License-Identifier: MIT
"""Dynamic code through `snkpy`: the functions of bench/vm_jit/anys.py, whose types no inference finds.

The general form runs and records which types come; the guarded one is made with that. Both give the VM's
results, also for inputs whose types were not recorded, and where each guard is made to fail in turn.

    python tests/any_test.py [--table] [--snakehead PATH] [--only NAME...]
"""

from __future__ import annotations

import argparse
import subprocess
import tempfile
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import harness  # which puts the package on the path
from py_runtime import Runtime
from py_test import COMPILER, ROOT, passes
from snkbe.interp import Host, Interpreter
from snkbe.ir import Module
from snkbe.machine import Machine, Scalar
from snkbe.passes import run_passes
from snkbe.table import Table, core_table
from snkpy import image as im
from snkpy.front import T_ANY, translate
from snkpy.image import Func, Image, read_image
from snkpy.ops import extend

LONG = ["(4, 5, 2.0, 30)"]  # not run for each guard
Seen = dict[str, dict[int, list[str]]]
# the calls recorded, and calls beside them
CALLS: dict[str, tuple[list[str], list[str]]] = {
    "poly": (["(300, 1, 7)", "(300, 0.5, 7)"], ["(3, 1 << 60, 7)", "(4, 1 << 46, 1 << 45)", "(2, 1e300, 5)", "(10, 1.5, 0.5)"]),
    "collatz": (["(1, 30)"], ["(5, 9)", "(0, 3)"]),
    "total": (
        ["([j if j % 3 != 0 else j * 0.5 for j in range(20)], 2, 0)"],
        ["([j for j in range(9)], 2, 0)", "([0.5, 1], 1, 0.5)", '(["a", "b"], 1, "")', "([1, None], 1, 0)", "([(1 << 47) - 1, 1], 2, 0)", "([], 1, 3)"],
    ),
    "mandel": (["(2, 3, 2.0, 8)"], ["(4, 5, 2.0, 30)", "(4, 4.0, 2, 9)", "(0, 1, 2.0, 3)"]),
    "turns": (["(20, 0)"], ["(8.0, 0.5)", "(0, 3)", "(7, 0.5)"]),
}


def make_image(compiler: Path, folder: Path) -> tuple[bytes, dict[tuple[str, str], str]]:
    """The functions and a call of each, and what the VM prints."""
    text = (ROOT / "bench" / "vm_jit" / "anys.py").read_text()
    lines = ["def main():"]
    order: list[tuple[str, str]] = []
    for name, (recorded, others) in CALLS.items():
        for call in recorded + others:
            order.append((name, call))
            lines += ["    try:", f"        print(repr({name}{call}))", "    except (TypeError, ZeroDivisionError) as e:"]
            lines += ["        print(type(e).__name__)"]
    path = folder / "programs.py"
    path.write_text("# snakehead: dynamic\n" + text[text.index("def ") :].split("def timed(")[0] + "\n".join([*lines, "", "", "main()", ""]))
    done = subprocess.run([compiler, "vm", path, "--run"], capture_output=True, text=True, timeout=100)
    if done.returncode != 0:
        raise SystemExit(done.stderr[-2000:])
    printed = done.stdout.splitlines()
    return (folder / "programs.shbc").read_bytes(), {order[i]: printed[i] for i in range(len(order))}


def takes(image: Image, f: Func, args: list[object]) -> bool:
    """Whether the function (one of those a def was compiled to) is for these arguments."""
    for i in range(len(args)):
        t, x = image.types[f.params[i]], args[i]
        if t != T_ANY and t[0] != {int: im.INT, float: im.FLOAT}.get(type(x), -1):
            return False
    return True


def find(image: Image, name: str, args: list[object]) -> str:
    fits = [n for n, f in image.functions.items() if n.split("[")[0] == f"programs.{name}" and takes(image, f, args)]
    # (the one with the fewest Anys)
    return min(fits, key=lambda n: sum(image.types[p] == T_ANY for p in image.functions[n].params))


def run(m: Module, table: Table, image: Image, call: str, link: str, force: Host | None = None) -> tuple[str, int, Runtime]:
    rt = Runtime(image.constants, [])
    hosts = rt.hosts()
    if force is not None:
        hosts["snk_force"] = force
    it = Interpreter(m, table, hosts)
    args = eval(call)
    f = image.functions[link]
    words: list[Scalar] = []
    for i in range(len(args)):
        t = image.types[f.params[i]]
        words.append(rt.box(it.machine, args[i]) if t == T_ANY else rt.word(args[i]) if t == [im.INT] else args[i])
    fuel = it.fuel
    value, raised = it.run(link, words)
    t = image.types[f.result]
    result = rt.unbox(it.machine, value) if t == T_ANY else rt.number(value) if t == [im.INT] else value
    return rt.raised if raised else repr(result), fuel - it.fuel, rt


def recorded(image: Image, table: Table, name: str) -> tuple[Seen, list[str]]:
    """What the general form sees in the calls that are recorded; and the functions that they are of."""
    seen: Seen = {}
    links: list[str] = []
    for call in CALLS[name][0]:
        link = find(image, name, list(eval(call)))
        m = translate(image, table, [link], record=True)
        run_passes(m, table, passes({}, [0.0]))
        _, _, rt = run(m, table, image, call, link)
        for k in rt.seen:
            seen[list(image.functions)[k]] = rt.seen[k]
        links.append(link)
    return seen, links


SHARE = 4  # the guards of a function are shared among so many jobs


def with_rest(m: Module, rest: Module) -> Module:
    """The one function, with what it calls and leaves to."""
    have = [f.name for f in m.functions if f.blocks or f.linkage == "import" and f.conv == "c"]
    m.functions = [f for f in m.functions if f.name in have] + [f for f in rest.functions if f.name not in have]
    return m


def fail_in_turn(job: tuple[bytes, str, dict[tuple[str, str], str], int]) -> tuple[int, int]:
    data, name, printed, first = job
    image = read_image(data)
    table = core_table()
    extend(table)
    seen, links = recorded(image, table, name)
    guards = failed = 0
    for call in CALLS[name][0] + [c for c in CALLS[name][1][:3] if c not in LONG]:
        link = find(image, name, list(eval(call)))
        if link not in links:  # (nothing is taken for granted in it)
            continue
        rest = translate(image, table, [link], True, seen=seen)
        run_passes(rest, table, passes({}, [0.0]))
        k = first
        while True:
            m = translate(image, table, [link], True, (link, k), True, seen)
            if m.function("snk_force") is None:
                break
            run_passes(m, table, passes({}, [0.0]), k < SHARE)
            with_rest(m, rest)
            for turn in [1, 3]:
                asked = [0]

                def force(_m: Machine, _a: list[Scalar], turn: int = turn, asked: list[int] = asked) -> list[Scalar]:
                    asked[0] += 1
                    return [1 if asked[0] == turn else 0]

                got, _, _ = run(m, table, image, call, link, force)
                failed += asked[0] >= turn
                if got != printed[(name, call)]:
                    raise SystemExit(f"{link}{call}: guard {k} fails, time {turn}: {got}, not {printed[(name, call)]}")
            k += SHARE
            guards += 1
    return guards, failed


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--table", action="store_true")
    ap.add_argument("--only", nargs="*")
    ap.add_argument("--snakehead", type=Path, default=COMPILER)
    opts = ap.parse_args()
    table = core_table()
    extend(table)
    with tempfile.TemporaryDirectory() as tmp:
        data, printed = make_image(opts.snakehead, Path(tmp))
    image = read_image(data)
    names = opts.only or list(CALLS)
    compared = 0
    for name in names:
        seen, links = recorded(image, table, name)
        made: dict[tuple[str, bool], Module] = {}
        for call in CALLS[name][0] + CALLS[name][1]:
            link = find(image, name, list(eval(call)))
            row: list[str] = []
            # (of a function that no call was recorded of, the general form alone)
            for guarded in [False, True] if link in links else [False]:
                if (link, guarded) not in made:
                    m = translate(image, table, [link], guarded, alone=guarded, seen=seen)
                    run_passes(m, table, passes({}, [0.0]), True)
                    if guarded:
                        rest = translate(image, table, [link], True, seen=seen)
                        run_passes(rest, table, passes({}, [0.0]))
                        with_rest(m, rest)
                    made[(link, guarded)] = m
                m = made[(link, guarded)]
                got, steps, rt = run(m, table, image, call, link)
                compared += 1
                if got != printed[(name, call)]:
                    raise SystemExit(f"{link}{call}, guarded {guarded}: {got}, not {printed[(name, call)]}")
                fn = m.function(link)
                assert fn is not None
                row.append(f"{sum(len(b.insts) for b in fn.blocks):4} {steps:7} {sum(rt.calls.values()):5}")
            if opts.table:
                print(f"{link.removeprefix('programs.') + call[:32]:55}", " | ".join(row))
    if opts.table:
        print("(general | guarded: instructions of the function, instructions run, calls of the runtime)")
    print(f"any: {compared} results the VM's")
    with ProcessPoolExecutor(4) as pool:
        done = list(pool.map(fail_in_turn, [(data, name, printed, i) for name in names for i in range(SHARE)]))
    print(f"guards: {sum(n for n, _ in done)}, each made to fail in turn, {sum(f for _, f in done)} times: the same results")


if __name__ == "__main__":
    main()
