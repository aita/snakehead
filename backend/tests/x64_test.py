# SPDX-License-Identifier: MIT
"""Machine code of `snkx64`, against MIR's interpreter.

- random programs of ints, floats and branches in loops, each compiled with all registers and with few, so that values
  go to memory; each run in a process of its own, which a crash ends;
- each predicate of `icmp`, on numbers;
- the functions of tests/py_test.py in the general and in the guarded form, against what the VM printed. A run that
  calls the runtime is left out: there is none here.

    python tests/x64_test.py [--seeds 0:200] [--show SEED]
"""

from __future__ import annotations

import argparse
import copy
import ctypes
import multiprocessing
import os
import random
import struct
import tempfile
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import harness  # noqa: F401  (which puts the package on the path)
import py_test
from gen import FLOATS
from machine_code import Code
from py_runtime import load_image

from snkbe.cfg import Cfg, drop_unreached
from snkbe.interp import Interpreter
from snkbe.ir import (
    Block,
    FloatConst,
    Function,
    Inst,
    IntConst,
    Module,
    Operand,
    Target,
    Value,
)
from snkbe.layout import DataLayout
from snkbe.machine import OutOfFuel, Scalar
from snkbe.passes import Pass, run_passes
from snkbe.printer import show_module
from snkbe.ranges import RANGES
from snkbe.simplify import SIMPLIFY
from snkbe.table import FCMP, core_table
from snkbe.ty import CODE, DATA, F64, I8, I64, Type
from snkbe.verify import verify
from snkpy.front import translate
from snkpy.ops import extend
from snkgen.target import Refused
from snkx64.emit import compile_module

REGISTERS = [99, 5, 2]
EDGES = [
    0,
    1,
    2,
    -1,
    7,
    255,
    1 << 31,
    -(1 << 31),
    (1 << 31) - 1,
    1 << 32,
    (1 << 63) - 1,
    -(1 << 63),
]


class Gen:
    """One function, whose blocks go anywhere forward and back to blocks that dominate them; it ends by a count."""

    def __init__(self, seed: int) -> None:
        self.rng = random.Random(seed)
        self.count = 0
        self.insts: list[Inst] = []
        self.pool: list[Value] = []

    def value(self, t: Type) -> Value:
        self.count += 1
        return Value(f"v{self.count}", t)

    def constant(self, t: Type) -> Operand:
        if t == F64:
            return FloatConst(F64, self.rng.choice(FLOATS))
        if t == I8:
            return IntConst(I8, self.rng.randint(0, 1))
        return IntConst(
            I64,
            self.rng.choice(EDGES)
            if self.rng.random() < 0.4
            else self.rng.randint(-9, 99),
        )

    def pick(self, t: Type) -> Operand:
        fits = [v for v in self.pool if v.type == t]
        if fits and self.rng.random() < 0.8:
            return fits[-1 - min(int(self.rng.expovariate(0.3)), len(fits) - 1)]
        return self.constant(t)

    def emit(
        self,
        op: str,
        t: Type | None,
        args: list[Operand],
        results: list[Type],
        pred: str = "",
    ) -> None:
        out = [self.value(r) for r in results]
        self.insts.append(Inst(op, t, args, out, pred))
        self.pool += out

    def one(self) -> None:
        rng = self.rng
        kind = rng.random()
        if kind < 0.3:
            self.emit(
                rng.choice(["add", "sub", "mul", "and", "or", "xor"]),
                I64,
                [self.pick(I64), self.pick(I64)],
                [I64],
            )
        elif kind < 0.34:  # (small numbers, so that some are equal)
            self.emit("and", I64, [self.pick(I64), IntConst(I64, 3)], [I64])
        elif kind < 0.42:
            self.emit(
                rng.choice(["add_ovf", "sub_ovf", "mul_ovf"]),
                I64,
                [self.pick(I64), self.pick(I64)],
                [I64, I8],
            )
        elif kind < 0.5:
            by: Operand = IntConst(I64, rng.randint(0, 63))
            if rng.random() < 0.5:
                self.emit("and", I64, [self.pick(I64), by], [I64])
                by = self.pool[-1]
            self.emit(rng.choice(["shl", "lshr", "ashr"]), I64, [self.pick(I64), by], [I64])
        elif kind < 0.55:
            divisor = IntConst(I64, rng.choice([2, 3, -7, 10, 1 << 32, 1 << 40]))
            self.emit(rng.choice(["sdiv", "srem"]), I64, [self.pick(I64), divisor], [I64])
        elif kind < 0.65:
            preds = ["eq", "ne", "slt", "sle", "sgt", "sge", "ult", "ule", "ugt", "uge"]
            self.emit(
                "icmp", I64, [self.pick(I64), self.pick(I64)], [I8], rng.choice(preds)
            )
        elif kind < 0.72:
            self.emit(
                "fcmp", F64, [self.pick(F64), self.pick(F64)], [I8], rng.choice(FCMP)
            )
        elif kind < 0.88:
            self.emit(
                rng.choice(["fadd", "fsub", "fmul", "fdiv"]),
                F64,
                [self.pick(F64), self.pick(F64)],
                [F64],
            )
        elif kind < 0.92:
            self.emit(rng.choice(["fneg", "fabs"]), F64, [self.pick(F64)], [F64])
        elif kind < 0.95:
            self.emit("stof", F64, [self.pick(I64)], [F64])
        elif kind < 0.98:
            self.emit(
                "select", I64, [self.pick(I8), self.pick(I64), self.pick(I64)], [I64]
            )
        else:
            self.emit(
                rng.choice(["and", "or", "xor"]),
                I8,
                [self.pick(I8), self.pick(I8)],
                [I8],
            )

    def make(self) -> Module:
        rng = self.rng
        n = rng.choice([1, 3, 6, 10, 16])
        params = [
            Value(f"p{i}", rng.choice([I64, I64, F64]))
            for i in range(rng.randint(1, 11))
        ]
        fn = Function(
            "f", params, [rng.choice([I64, F64]), rng.choice([I64, I8])], [], "export"
        )
        for i in range(n):  # first the graph
            last = Inst("ret")
            if i + 1 < n:
                ways = [
                    Target(f"b{rng.randint(i + 1, min(n - 1, i + 3))}", [])
                    for _ in range(2)
                ]
                last = (
                    Inst("brif", targets=ways)
                    if rng.random() < 0.6
                    else Inst("br", targets=ways[:1])
                )
            fn.blocks.append(Block(f"b{i}", [], [last]))
        drop_unreached(fn)
        cfg = Cfg(fn)
        for i in range(1, len(fn.blocks)):  # and the ways back
            last = fn.blocks[i].insts[-1]
            heads = [h for h in range(1, i + 1) if cfg.dominates(h, i)]
            if heads and rng.random() < 0.35 and last.op == "br":
                fn.blocks[i].insts[-1] = Inst(
                    "brif",
                    targets=[
                        Target(fn.blocks[rng.choice(heads)].name, []),
                        last.targets[0],
                    ],
                )
        cfg = Cfg(fn)
        for b in fn.blocks[1:]:
            b.params = [Value(f"left_{b.name}", I64)] + [
                self.value(rng.choice([I64, I64, F64, I8]))
                for _ in range(rng.choice([0, 1, 2, 4]))
            ]
        by_name = {b.name: b for b in fn.blocks}
        pools: dict[int, list[Value]] = {}
        for i in cfg.order:
            b = fn.blocks[i]
            left: Operand = IntConst(I64, 30) if i == 0 else b.params[0]
            self.pool = list(fn.params) if i == 0 else pools[cfg.idom[i]] + b.params[1:]
            self.insts = []
            for _ in range(rng.choice([0, 1, 3, 7, 14])):
                self.one()
            pools[i] = list(self.pool)
            last = b.insts[-1]
            if last.op == "ret":
                last.args = [self.pick(t) for t in fn.results]
            elif last.op == "brif":
                last.args = [self.pick(I8)]
            back = any(cfg.back_edge(i, j) for j in cfg.targets[i])
            if last.targets:
                self.insts.append(
                    Inst(
                        "sub", I64, [left, IntConst(I64, 1)], [less := self.value(I64)]
                    )
                )
                if back:  # it goes on while there is some left
                    self.insts.append(
                        Inst(
                            "icmp",
                            I64,
                            [less, IntConst(I64, 0)],
                            [more := self.value(I8)],
                            "sgt",
                        )
                    )
                    last.args = [more]
            for t in last.targets:
                t.args = [
                    less,
                    *[self.pick(p.type) for p in by_name[t.block].params[1:]],
                ]
            b.insts = [*self.insts, last]
        return Module(DataLayout(ptrs={CODE: 64, DATA: 64}), [], [], [fn])


# ---- running code


def shown(values: list[Scalar], types: list[Type]) -> str:
    out: list[str] = []
    for v, t in zip(values, types):
        if t == F64:
            assert isinstance(v, float)
            out.append("nan" if v != v else struct.pack(">d", v).hex())
        else:
            assert isinstance(v, int)
            out.append(str(v & 255 if t == I8 else v))
    return ", ".join(out)


def check(seed: int) -> str:
    """One random program: "" or what is wrong."""
    table = core_table()
    made = Gen(seed).make()
    verify(made, table)
    rng = random.Random(seed)
    inputs: list[list[Scalar]] = []
    for _ in range(4):
        inputs.append(
            [
                rng.choice(FLOATS)
                if p.type == F64
                else rng.choice([*EDGES, rng.randint(-99, 99)])
                for p in made.functions[0].params
            ]
        )
    want: list[str] = []
    for args in inputs:
        want.append(
            shown(
                Interpreter(made, table, {}).run("f", args), made.functions[0].results
            )
        )
    for optimised in [False, True]:
        for registers in REGISTERS:
            m = copy.deepcopy(made)
            if optimised:
                run_passes(
                    m,
                    table,
                    [
                        Pass(
                            "known", lambda _m, _t: None, [], ["no-ops", "core-types"]
                        ),
                        RANGES,
                        SIMPLIFY,
                    ],
                    True,
                )
            f = m.functions[0]
            code, starts, _ = compile_module(m, registers)
            call = Code(code, starts).function(f)
            for i in range(len(inputs)):
                r = call(*inputs[i])
                got = shown([r.a, r.b], f.results)
                if got != want[i]:
                    return f"seed {seed}, {registers} registers, optimised {optimised}, {inputs[i]}: {got}, not {want[i]}"
    return ""


def check_comparisons() -> int:
    """Each predicate, with a number on either side or none, as a value and before a branch; and select, on few numbers."""
    table = core_table()
    a, b, c, r = Value("a", I64), Value("b", I64), Value("c", I8), Value("r", I64)
    some = [0, 1, 5, -1, 1 << 40, -(1 << 63)]
    done = 0
    for pred in ["eq", "ne", "slt", "sle", "sgt", "sge", "ult", "ule", "ugt", "uge"]:
        for number in [None, *some]:
            for left in [False, True] if number is not None else [False]:
                x: Operand = IntConst(I64, number) if left and number is not None else a
                y: Operand = (
                    b if number is None else a if left else IntConst(I64, number)
                )
                test = Inst("icmp", I64, [x, y], [c], pred)
                as_value = [
                    Block(
                        "e",
                        [],
                        [
                            test,
                            Inst("select", I64, [c, IntConst(I64, 3), b], [r]),
                            Inst("ret", None, [r, c]),
                        ],
                    )
                ]
                ends = [
                    Block(
                        n, [], [Inst("ret", None, [IntConst(I64, k), IntConst(I8, k)])]
                    )
                    for n, k in [("t", 1), ("f", 0)]
                ]
                branch = [
                    Block(
                        "e",
                        [],
                        [
                            test,
                            Inst(
                                "brif",
                                None,
                                [c],
                                targets=[Target("t", []), Target("f", [])],
                            ),
                        ],
                    ),
                    *ends,
                ]
                for blocks in [as_value, branch]:
                    fn = Function(
                        "f", [a, b], [I64, I8], copy.deepcopy(blocks), "export"
                    )
                    m = Module(DataLayout(ptrs={CODE: 64, DATA: 64}), [], [], [fn])
                    it = Interpreter(m, table, {})
                    wants = [
                        (p, q, shown(it.run("f", [p, q]), fn.results))
                        for p in some
                        for q in some
                    ]
                    code, starts, _ = compile_module(m)
                    call = Code(code, starts).function(fn)
                    for p, q, want in wants:
                        got = call(p, q)
                        done += 1
                        if shown([got.a, got.b], fn.results) != want:
                            raise SystemExit(
                                f"{pred} {x} {y}: of {p}, {q} it gives {got.a}, {got.b}, not {want}"
                            )
    return done


def check_divisors() -> int:
    """By a number: small ones, powers of two and what is beside them, and some between; of dividends at the ends and beside multiples."""
    rng = random.Random(1)
    a, q, r = Value("a", I64), Value("q", I64), Value("r", I64)
    some = {1, -1, -7, -(1 << 31), (1 << 31) + 11, *range(2, 40), 100, 1000, 7919, 10**9, *[rng.randrange(3, 1 << rng.randrange(3, 32)) for _ in range(150)]}
    some |= {d for k in range(2, 32) for d in [(1 << k) - 1, 1 << k, (1 << k) + 1]}
    done = 0
    for d in sorted(some):
        for registers in [99, 0]:
            body = [Inst("sdiv", I64, [a, IntConst(I64, d)], [q]), Inst("srem", I64, [a, IntConst(I64, d)], [r]), Inst("ret", None, [q, r])]
            fn = Function("f", [a], [I64, I64], [Block("e", [], body)], "export")
            code, starts, _ = compile_module(Module(DataLayout(ptrs={CODE: 64, DATA: 64}), [], [], [fn]), registers)
            call = Code(code, starts).function(fn)
            most = ((1 << 63) - 1) // abs(d)
            by = [0, 1, 2, most, most - 1, *[rng.randint(0, most) for _ in range(12)], *[min(most, rng.getrandbits(47)) for _ in range(4)]]
            for n in {s * (k * abs(d)) + e for k in by for s in [1, -1] for e in [-1, 0, 1]} | {(1 << 63) - 1, -(1 << 63) + 1, -(1 << 63)}:
                if not -(1 << 63) <= n < 1 << 63 or n == -(1 << 63) and d == -1:
                    continue
                want = abs(n) // abs(d) * (1 if (n < 0) == (d < 0) else -1)
                got = call(n)
                done += 1
                if (got.a, got.b) != (want, n - want * d):
                    raise SystemExit(f"{n} by {d}: {got.a}, {got.b}, not {want}, {n - want * d}")
    return done


def one(seed: int, answer: "multiprocessing.queues.Queue[str]") -> None:
    try:
        answer.put(check(seed))
    except (Refused, OutOfFuel) as e:
        answer.put(f"seed {seed}: {type(e).__name__}: {e}")


NO_RUNTIME = 77


def one_function(link: str, m: Module, n: int, registers: int) -> str:
    code, starts, symbols = compile_module(m, registers)
    away = ctypes.CFUNCTYPE(None)(lambda: os._exit(NO_RUNTIME))
    patched = bytearray(code)
    for at, _ in symbols:
        patched[at : at + 8] = (ctypes.cast(away, ctypes.c_void_p).value or 0).to_bytes(
            8, "little"
        )
    fn = m.function(link)
    assert fn is not None
    r = Code(bytes(patched), starts).function(fn)(2 * n)
    if len(fn.results) > 1 and r.b:
        return "an error"
    word = r if isinstance(r, int) else r.a
    if isinstance(word, float):
        return str(word)
    return str(word >> 1) if word & 1 == 0 else "a large int"


def check_functions() -> tuple[int, int]:
    """How many calls gave what the VM printed, and how many wanted the runtime."""
    table = core_table()
    extend(table)
    with tempfile.TemporaryDirectory() as tmp:
        data, printed = py_test.make_image(py_test.COMPILER, Path(tmp))
    image = load_image(data)
    right = left = k = 0
    context = multiprocessing.get_context("fork")
    for name, inputs in (py_test.TYPED | py_test.OURS).items():
        for guarded, direct in [(False, False), (True, False), (False, True), (True, True)]:
            m = translate(image, table, [f"programs.{name}"], guarded, direct=direct)
            if not direct:
                run_passes(m, table, py_test.passes({}, [0.0]))
            for i in range(len(inputs)):
                for registers in REGISTERS:
                    if abs(inputs[i]) >= 1 << 62:
                        continue
                    answer = context.SimpleQueue()

                    def job() -> None:
                        answer.put(
                            one_function(f"programs.{name}", m, inputs[i], registers)
                        )

                    p = context.Process(target=job)
                    p.start()
                    p.join(20)
                    if p.exitcode == NO_RUNTIME:
                        left += 1
                        continue
                    if p.exitcode != 0:
                        p.kill()
                        raise SystemExit(
                            f"{name}({inputs[i]}), guarded {guarded}, {registers} registers: it ends by {p.exitcode}"
                        )
                    got = answer.get()
                    if got != printed[k + i]:
                        raise SystemExit(
                            f"{name}({inputs[i]}), guarded {guarded}, {registers} registers: {got}, not {printed[k + i]}"
                        )
                    right += 1
        k += len(inputs)
    return right, left


def alone(seeds: list[int]) -> list[str]:
    """Each program in a process of its own."""
    out: list[str] = []
    context = multiprocessing.get_context("fork")
    for seed in seeds:
        answer: "multiprocessing.queues.Queue[str]" = context.Queue()
        p = context.Process(target=one, args=(seed, answer))
        p.start()
        p.join(20)
        if p.is_alive():
            p.kill()
            out.append(f"seed {seed}: it does not end")
        elif p.exitcode:
            out.append(f"seed {seed}: it ends by {p.exitcode}")
        else:
            said = answer.get()
            if said:
                out.append(said)
    return out


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seeds", default="0:200")
    ap.add_argument("--show", type=int)
    opts = ap.parse_args()
    if opts.show is not None:
        print(show_module(Gen(opts.show).make(), core_table()))
        print(check(opts.show))
        return
    first, last = [int(x) for x in opts.seeds.split(":")]
    shares = [list(range(first + i, last, 8)) for i in range(8)]
    with ProcessPoolExecutor(4) as pool:
        faults = [f for some in pool.map(alone, shares) for f in some]
    for f in faults[:15]:
        print(f)
    print(f"x64: {check_comparisons()} comparisons as they should be")
    print(f"x64: {check_divisors()} divisions by a number as they should be")
    right, left = check_functions()
    print(
        f"x64: {right} calls of functions gave what the VM gives, {left} want the runtime"
    )
    print(
        f"x64: {last - first} random programs, {len(REGISTERS)} numbers of registers, {len(faults)} faults"
    )
    if faults:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
