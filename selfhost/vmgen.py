# SPDX-License-Identifier: MIT
"""The VM's generator (compiler/lib/vm/vmgen.ml), in part: reads programs' HIR as JSON (`snakehead hir`)
and makes the image `snakehead vm --from-hir` writes, byte for byte, or says what it does not
generate yet (docs/design/self-hosting-vm.md).

    vmgen.py [--repeat N] LIST       LIST: lines of `HIR.json IMAGE`, the image's hex digits written
"""

from __future__ import annotations

import sys
from time import perf_counter

from hir import (
    Assign,
    Expr,
    Func,
    Handler,
    If,
    Leaf,
    Local,
    Param,
    Program,
    Raise,
    Return,
    Stmt,
    TGen,
    TIter,
    Try,
    TTuple,
    Ty,
    Var,
)
from hir_json import read_document
from hostio import read_text, write_text
from image import NotPorted, Unsupported
from json_value import parse
from vm_code import Code, Frame, Locals, emit_func
from vm_ops import GEN, LOADNIL, NEWTUP, RET0
from vm_stmt import stmts
from vm_types import BOOL, Gen, tuple_type


def has_yield(f: Func) -> bool:
    return f.generator or f.is_async


def cell(g: Gen, v: Var) -> int:
    return tuple_type(g, TTuple((v.ty,)), 0)


def compile_body(g: Gen, params: list[Param], ret: Ty, generator: bool, body: list[Stmt]) -> Code:
    code = Code()
    match ret:
        case TIter(t) | TGen(t, _, _):
            code.yields = t
        case _:
            pass
    if generator:
        # a generator's call makes the generator, its arguments in its registers
        code.abc(GEN, 0, 0, 0)
    names = Locals()
    names.block(body)
    held: list[Var] = []
    for p in params:
        r = code.temp(0)
        code.vars[p.var.id] = r
        code.var_regs[r] = True
        held.append(p.var)
    given = {v.id: True for v in held}
    own: list[Var] = []
    for v in names.vars:
        code.reg_of(v, 0)
        own.append(v)
        if v.id not in given:
            held.append(v)
    # the registers given so far are the variables' for the whole call: each holds its variable's values (a
    # cell, a 1-tuple, for one a closure shares and changes), or the 0 the call clears it to. (A
    # parameter a closure changes holds the argument until its cell is made: left untyped.)
    for v in held:
        if v.boxed:
            if v.id not in given:
                code.rtypes.append((code.vars[v.id], TTuple((v.ty,))))
        elif not v.is_global:
            code.rtypes.append((code.vars[v.id], v.ty))
    for p in params:
        if p.var.boxed:
            r = code.vars[p.var.id]
            code.abc(NEWTUP, r, r, 1)
            code.word(cell(g, p.var))
    for v in own:
        if v.boxed and v.id not in given:
            r = code.vars[v.id]
            code.abc(LOADNIL, r, 0, 0)
            code.abc(NEWTUP, r, r, 1)
            code.word(cell(g, v))
    stmts(g, code, body)
    code.abc(RET0, 0, 0, 0)
    return code


def init_once(g: Gen, f: Func) -> list[Stmt]:
    """A module's initialisation runs once: the first import runs the top, a later one nothing; marked as
    started before the top runs, unmarked again when it raises."""
    done = Var(-900000, BOOL, True, False, False, "$done", "", f.module)

    def mark(v: int) -> Stmt:
        return Stmt(Assign(done, Expr(Leaf("bool", v), BOOL, f.line)), -1, f.line)

    base = [c for c in g.program.classes if c.builtin and c.name == "BaseException"]
    reset = Handler(base, None, [mark(0), Stmt(Raise(None, None), -1, f.line)])
    return [
        Stmt(If(Expr(Local(done), BOOL, f.line), [Stmt(Return(None), -1, f.line)], []), -1, f.line),
        mark(1),
        Stmt(Try(f.body, [reset], [], []), -1, f.line),
    ]


def shown_name(f: Func) -> str:
    if f.name == "$init" or f.name == "$start":
        return "<module>"
    if f.name == "lambda":
        return "<lambda>"
    return f.name if f.traceback_name is None else f.traceback_name


def compile_func(g: Gen, file: str, f: Func) -> None:
    g.here_mod = f.module
    g.in_init = f.name == "$init"
    if f.host:
        return
    if len(f.tparams) > 0:
        raise NotPorted("generic functions")
    if len(f.captures) > 0 or f.captures_self is not None:
        raise NotPorted("closures")
    body = init_once(g, f) if g.in_init else f.body
    code = compile_body(g, f.params, f.result, has_yield(f), body)
    shown = shown_name(f)
    emit_func(g, Frame(f"{f.module}.{f.name}", shown, shown, file, f.line, len(f.params), f.params, f.result), code)


def compile_program(p: Program) -> bytearray:
    g = Gen(p)
    root = p.modules[p.root]
    for m in p.modules:
        if m.dynamic:
            raise NotPorted("dynamic code")
        if len(m.closures) > 0 or len(m.method_closures) > 0:
            raise NotPorted("closures")
        if any(not c.host for c in m.classes):
            raise NotPorted("classes")
        g.lines[file_of(p, m is root, m.file)] = m.source.split("\n")
    for m in p.modules:
        for f in m.funcs:
            compile_func(g, file_of(p, m is root, m.file), f)
    # the first module's start, or with no initialisation the function its main guard calls
    entry = f"{root.name}.$start"
    if root.main is not None and not any(f.name == "$start" for f in root.funcs):
        entry = f"{root.main.module}.{root.main.name}"
    return g.image.write(entry)


def file_of(p: Program, is_root: bool, file: str) -> str:
    return file.split("/")[-1] if is_root else file


def main() -> None:
    # (the passes walk trees: as deep as the native stack holds)
    sys.setrecursionlimit(100_000)
    args = sys.argv[1:]
    repeat = 1
    if len(args) == 3 and args[0] == "--repeat":
        repeat = int(args[1])
        args = args[2:]
    if len(args) != 1:
        print("usage: vmgen.py [--repeat N] LIST")
        sys.exit(2)
    reading = 0.0
    running = 0.0
    images = 0
    size = 0
    for line in read_text(args[0]).splitlines():
        path, _, out = line.partition(" ")
        text = read_text(path)
        start = perf_counter()
        doc = read_document(parse(text))
        reading += perf_counter() - start
        try:
            best = 0.0
            image = bytearray()
            for i in range(repeat):
                start = perf_counter()
                image = compile_program(doc.program)
                took = perf_counter() - start
                best = took if i == 0 else min(best, took)
            running += best
            images += 1
            size += len(image)
            write_text(out, image.hex())
            print(f"image {path}")
        except NotPorted as e:
            print(f"not-ported {path} {e.what}")
        except Unsupported as e:
            print(f"unsupported {path} {e.text}")
    print(f"{images} images, {size} bytes; read {reading:.3f} s, generate {running:.3f} s")


if __name__ == "__main__":
    main()
