# SPDX-License-Identifier: MIT
"""The pass manager: runs passes in the order given and holds them to what they say.

A pass names the properties it requires and those it provides; a property is kept until a pass
says it breaks it. With `check`, the verifier runs after every pass and the module has to survive
its text form, so a pass that leaves something the text cannot say is caught where it happens.
"""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass, field

from snkbe.ir import Module
from snkbe.layout import MirError
from snkbe.parser import parse
from snkbe.printer import show_module
from snkbe.table import Table
from snkbe.verify import verify


@dataclass
class Pass:
    name: str
    run: Callable[[Module, Table], None]
    requires: list[str] = field(default_factory=list)
    provides: list[str] = field(default_factory=list)
    breaks: list[str] = field(default_factory=list)


def run_passes(
    module: Module,
    table: Table,
    passes: list[Pass],
    check: bool = False,
    after: Callable[[str, Module], None] | None = None,
) -> list[str]:
    """Changes the module; the properties it ends with. `after` sees it after each pass."""
    verify(module, table)
    have: list[str] = []
    for p in passes:
        for need in p.requires:
            if need not in have:
                raise MirError(f"the pass '{p.name}' requires '{need}', which nothing provides")
        p.run(module, table)
        have = [h for h in have if h not in p.breaks]
        for got in p.provides:
            if got not in have:
                have.append(got)
        if check:
            try:
                verify(module, table)
                text = show_module(module, table)
                if show_module(parse(text, table), table) != text:
                    raise MirError("the text form reads back as another module")
            except MirError as e:
                raise MirError(f"after the pass '{p.name}': {e}") from None
        if after is not None:
            after(p.name, module)
    return have
