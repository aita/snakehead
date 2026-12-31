# SPDX-License-Identifier: MIT
"""Machine code of `snkx64` in this process: calling it, and each function of a program in all the forms its operands may have.

A function that `snkx64` refuses is left out; one that it takes has to be right. What a crash ends is a process of its own.
"""

from __future__ import annotations

import ctypes
import mmap
import multiprocessing
from collections.abc import Callable
from typing import Any

from harness import Program, show

from snkbe.expand import ERASE, EXPAND
from snkbe.ir import Block, FloatConst, Function, Inst, IntConst, Module, Operand, Value
from snkbe.layout import DataLayout
from snkbe.machine import Scalar
from snkbe.parser import parse
from snkbe.passes import run_passes
from snkbe.table import Table
from snkbe.ty import CODE, DATA, F32, F64, I8, Type, is_int
from snkgen.target import Refused
from snkx64.emit import compile_module

REGISTERS = [99, 1, 0]  # all; rcx alone, which shifts want; none


class Two(ctypes.Structure):
    _fields_ = [("a", ctypes.c_int64), ("b", ctypes.c_int64)]


class Mixed(ctypes.Structure):
    _fields_ = [("a", ctypes.c_double), ("b", ctypes.c_int64)]


class Code:
    """Machine code that can be called, for as long as this lives."""

    def __init__(self, code: bytes, starts: dict[str, int]) -> None:
        self.map = mmap.mmap(-1, len(code), prot=mmap.PROT_READ | mmap.PROT_WRITE | mmap.PROT_EXEC)
        self.map.write(code)
        self.base = ctypes.addressof(ctypes.c_char.from_buffer(self.map))
        self.starts = starts

    def function(self, fn: Function) -> "Callable[..., Any]":
        gives = ctypes.c_float if fn.results == [F32] else Mixed if fn.results[0] == F64 else Two if len(fn.results) > 1 else ctypes.c_int64
        kinds = [ctypes.c_double if p.type == F64 else ctypes.c_float if p.type == F32 else ctypes.c_int64 for p in fn.params]
        out = ctypes.CFUNCTYPE(gives, *kinds)(self.base + self.starts[fn.name])
        out.code = self  # type: ignore[attr-defined]  # (the memory lives as long as the function)
        return out


def given(v: Scalar, t: Type) -> Scalar:
    """An argument as a register holds it: an i8 has zeros above."""
    return v & 255 if t == I8 and isinstance(v, int) else v


def taken(v: Scalar, t: Type) -> str:
    if t == I8:
        assert isinstance(v, int)
        return show((v ^ 128) - 128) if 0 <= v < 256 else f"{v:#x}, which is no i8"
    if is_int(t) and isinstance(v, int):  # (of others nothing is said of the bits above)
        half = 1 << (t.bits - 1)
        return show((v & 2 * half - 1 ^ half) - half)
    return show(v)


def fixed(f: Function, i: int, v: Scalar) -> Function:
    """A function of one block with a constant in the place of parameter i, which it still takes."""
    t = f.params[i].type
    c: Operand = FloatConst(t, v) if isinstance(v, float) else IntConst(t, v if isinstance(v, int) else 0)
    insts: list[Inst] = []
    for n in f.blocks[0].insts:
        args = [c if isinstance(a, Value) and a is f.params[i] else a for a in n.args]
        insts.append(Inst(n.op, n.type, args, n.results, n.pred, n.align, n.callee, generics=n.generics))
    return Function(f.name, f.params, f.results, [Block("entry", [], insts)], "export")


def run_forms(program: Program, table: Table) -> tuple[int, list[str]]:
    """How many of the functions it takes, and what is wrong."""
    text = program.text.replace("code = 32, ptr = 32", "code = 64, ptr = 64")
    module = parse(text if "#![layout" in text else "#![layout(code = 64, ptr = 64)]\n" + text, table)
    run_passes(module, table, [EXPAND, ERASE])
    rows: dict[str, list[tuple[list[Scalar], str]]] = {}
    for call, want in zip(program.calls, program.want):
        rows.setdefault(call.name, []).append((call.args, want))
    took = 0
    faults: list[str] = []
    for name, some in rows.items():
        f = module.function(name)
        assert f is not None
        results = f.results

        def compiled(f: Function, registers: int) -> "Callable[..., Any]":
            code, starts, _ = compile_module(Module(DataLayout(ptrs={CODE: 64, DATA: 64}), [], [], [f]), registers)
            return Code(code, starts).function(f)

        def test(f: Function, rows: list[tuple[list[Scalar], str]], how: str) -> bool:
            for registers in REGISTERS:
                try:
                    call = compiled(f, registers)
                except Refused:
                    return False
                for args, want in rows:
                    r = call(*[given(args[i], f.params[i].type) for i in range(len(args))])
                    words = [r] if isinstance(r, (int, float)) else [r.a, r.b]
                    got = f"{name} = " + ", ".join([taken(words[i], results[i]) for i in range(len(results))])
                    if got != want:
                        faults.append(f"{program.id}: x64, {registers} registers{how}: of {args} '{got}', not '{want}'")
                        break
            return True

        took += test(f, some, "")
        for i in range(len(f.params) if len(f.blocks) == 1 else 0):
            by: dict[str, list[tuple[list[Scalar], str]]] = {}
            for row in some:
                by.setdefault(show(row[0][i]), []).append(row)
            for word, those in by.items():
                test(fixed(f, i, those[0][0][i]), those, f", operand {i} is {word}")
    return took, faults


def run_all(programs: list[Program], table: Table) -> tuple[dict[str, tuple[int, int]], list[str]]:
    """By operation, how many of its functions are taken, and of how many; and the faults."""
    context = multiprocessing.get_context("fork")
    counts: dict[str, tuple[int, int]] = {}
    faults: list[str] = []
    for p in programs:
        answer = context.SimpleQueue()
        job = context.Process(target=lambda: answer.put(run_forms(p, table)))
        job.start()
        while job.is_alive() and answer.empty():
            job.join(0.002)
        some = len({c.name for c in p.calls})
        took = 0
        if answer.empty():
            job.join()
            faults.append(f"{p.id}: x64: it ends by {job.exitcode}")
        else:
            took, wrong = answer.get()
            job.join()
            faults += wrong
        counts[p.id] = took, some
    return counts, faults

