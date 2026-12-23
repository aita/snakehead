# SPDX-License-Identifier: MIT
"""Extensions: instructions outside MIR's core, each with a meaning and a `library` in core MIR.

A backend that knows nothing of them still compiles them (`lower.py`). Two samples:
- `gc.shade`, the write barrier of an incremental collector: a language's own instruction, whose
  meaning is a call to its runtime;
- `sat.add`, a saturating add: one that a DSP has an instruction for, written out in MIR.
"""

from __future__ import annotations

from snkbe import bits
from snkbe.ir import Inst
from snkbe.machine import Machine, Scalar
from snkbe.table import Arg, Class, Effect, InstDef, LibFn, Part, Table, core_table, int_of, t_of
from snkbe.ty import show_type

SHADE_HOST = "snk_gc_shade"


def shade_library(inst: Inst) -> LibFn | None:
    return LibFn(SHADE_HOST, f"import fn ${SHADE_HOST}(ptr) c")


def mean_shade(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    return m.call(SHADE_HOST, a)


def saturate_library(inst: Inst) -> LibFn | None:
    t = show_type(t_of(inst))
    name = f"snkbe_sat_add_{t}"
    n = t_of(inst).bits
    return LibFn(
        name,
        f"""
fn ${name}({t} %a, {t} %b) -> {t} fast {{
@entry:
    %r, %over = add.ovf %a, %b
    %down = icmp slt %a, 0
    %limit = select %down, {t} {bits.least(n)}, {bits.low_mask(n)}
    %s = select %over, %limit, %r
    ret %s
}}
""",
    )


def mean_saturate(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    x, y, n = int_of(a[0]), int_of(a[1]), t_of(inst).bits
    r = bits.wrap(x + y, n)
    if not bits.add_overflows(x, y, r):
        return [r]
    return [bits.least(n) if x < 0 else bits.low_mask(n)]


def extensions() -> list[InstDef]:
    shade = InstDef(
        "gc.shade", "tells the collector of a reference about to be overwritten",
        [Part.ARG], [Arg.PTR], [], None, Effect.WRITE, mean_shade,
    )
    shade.library = shade_library
    saturate = InstDef(
        "sat.add", "adds; a sum that does not fit is the nearest value that does",
        [Part.ARG, Part.ARG], [Arg.T, Arg.T], [Arg.T], Class.INT, Effect.PURE, mean_saturate,
    )
    saturate.library = saturate_library
    return [shade, saturate]


def full_table() -> Table:
    """The core and the sample extensions."""
    t = core_table()
    for d in extensions():
        t.add(d)
    return t
