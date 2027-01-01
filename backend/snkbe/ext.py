# SPDX-License-Identifier: MIT
"""Two sample modules of ops, written in MIR: nothing in the package knows them.

- `sat`, a saturating add: one that a DSP has an instruction for;
- `gc`, the write barrier of an incremental collector, which is a call to a language's runtime.
"""

from __future__ import annotations

from snkbe.parser import parse
from snkbe.table import Table, core_table

SAT = """#![mir(1)]
module sat;

// adds; a sum that does not fit is the nearest value that does
#[pure, commutes]
pub op add<T: Int>(a: T, b: T) -> T {
    r, over = add_ovf(a, b);
    select(over, select(lt_s(a, 0), T::MIN, T::MAX), r)
}
"""

GC = """#![mir(1)]
module gc;

extern "C" { fn snk_gc_shade(p: ptr); }

// tells the collector of a reference about to be overwritten
#[reads(any), writes(any), allocates, collects, raises, runs]
pub op shade(p: ptr) {
    call snk_gc_shade(p);
}
"""


def full_table() -> Table:
    """The core and the samples."""
    t = core_table()
    for text in [SAT, GC]:
        parse(text, t)
    return t
