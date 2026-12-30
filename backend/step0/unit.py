# SPDX-License-Identifier: MIT
"""The whole way for one unit: `compile_unit` is what the VM calls."""

from __future__ import annotations

from step0.code import Unit, show
from step0.front import Front
from step0.lower import Lower
from step0.x86 import X86

ANY = 1 << 20


def compile_unit(
    code: list[int], consts: list[int], nregs: int, entry: int, loop: bool, regs: int, fail: int, every: int, lose: bool
) -> list[int]:
    """[guards, relocations, (where, what, bytes after)..., the code's bytes...]; [] where the
    unit is refused."""
    u = Front(code, consts, nregs, entry, loop).run()
    if u.why != "":
        return []
    Lower(u).run()
    x = X86(u, regs, fail, every, lose)
    x.run()
    out = [x.guards, len(x.relocs) // 3]
    out += x.relocs
    out += x.out
    return out


def explain(code: list[int], consts: list[int], nregs: int, entry: int, loop: bool) -> str:
    """The unit after each step, as text."""
    u = Front(code, consts, nregs, entry, loop).run()
    if u.why != "":
        return "refused: " + u.why + "\n"
    text = "-- MIR, with py\n" + show(u)
    Lower(u).run()
    text += "-- MIR, without py\n" + show(u)
    x = X86(u, ANY, -1, 1, False)
    x.run()
    text += "-- LIR\n" + show(u)
    return text + f"-- {len(x.out)} bytes, {x.guards} guards, {x.slots} places on the stack\n"
