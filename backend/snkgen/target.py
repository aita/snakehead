# SPDX-License-Identifier: MIT
"""What the shared parts ask of a processor: its rules, its registers, who saves which, and where a call's values are."""

from __future__ import annotations

from snkbe.shape import CALL, KINDS, Shape, Shapes
from snkbe.ty import show_type


class Refused(Exception):
    """This back end does not take the function. It is said before anything is written."""


# what an instruction does to the registers that a call may change
NO_CALL, CHANGES, LEAVES = range(3)
TAKEN = -2  # in place of a rule: another instruction does this one's work
NONE = -1


class Rule:
    """How one instruction of MIR, or several that belong together, become instructions of the processor's."""

    def __init__(self, name: str, op: int, breaks: list[int], calls: int = NO_CALL, pointer: bool = False, lends: list[int] | None = None) -> None:
        self.name = name
        self.op = op  # what the function that writes it makes of this is its own
        self.breaks = breaks  # the registers that it writes beside its results: ints', and 16 and up floats'
        self.lends = [] if lends is None else lends  # ... and those that it changes and gives back as they were
        self.calls = calls
        self.pointer = pointer  # a call, whose first argument is the function's address


class Target:
    def __init__(self, name: str) -> None:
        self.name = name
        self.rules: list[Rule] = []
        self.by_types: dict[str, int] = {}  # by an instruction and its types: the rule
        # registers that values may be in, in the order in which they are taken; and those that a call leaves as they are
        self.changed: list[int] = []
        self.saved: list[int] = []
        self.floats: list[int] = []  # (all are changed by a call)
        self.int_args: list[int] = []
        self.float_args: list[int] = []
        self.int_results: list[int] = []
        self.float_results: list[int] = []
        self.scales: list[int] = []  # what an index in an address may be multiplied by
        self.farthest = 0  # an address's offset is less than this, and not less than its negative

    # ---- the table

    def add(self, rule: Rule, kind: int, types: str) -> int:
        """`types`: as `i64 i64 -> i64`, several with commas between; `any`; or "": what only `fuse` says."""
        n = len(self.rules)
        self.rules.append(rule)
        for one in types.split(", ") if types else []:
            self.by_types[KINDS[kind] + " " + one] = n
        return n

    def allows(self, sh: Shape) -> bool:
        """Of an instruction that the table has: whether it does, whatever its operands are."""
        return True

    def known(self, shapes: Shapes) -> list[int]:
        """By shape, for as many as were asked for: the rule."""
        if self.name not in shapes.rules:
            shapes.rules[self.name] = []
        return shapes.rules[self.name]

    def rule(self, shapes: Shapes, number: int) -> int:
        """The rule of a shape by itself, or NONE."""
        known = self.known(shapes)
        while len(known) <= number:
            sh = shapes.all[len(known)]
            kind = KINDS[sh.kind]
            types = " ".join([show_type(shapes.types[t]) for t in sh.args] + ["->"] + [show_type(shapes.types[t]) for t in sh.results])
            r = self.call_rule(sh) if sh.kind == CALL else self.by_types.get(f"{kind} {types}", self.by_types.get(f"{kind} any", NONE))
            known.append(r if r != NONE and self.allows(sh) else NONE)
        return known[number]

    def takes(self, shapes: Shapes, number: int) -> bool:
        return self.rule(shapes, number) != NONE

    def call_rule(self, sh: Shape) -> int:
        raise NotImplementedError

    # ---- where a call's values are

    def convention(self, shapes: Shapes, types: list[int]) -> list[int]:
        """Where arguments of these types go: a register's number, or -1, -2 for the first and second on the stack."""
        out: list[int] = []
        ints = floats = stack = 0
        for t in types:
            if shapes.floats[t] and floats < len(self.float_args):
                out.append(self.float_args[floats])
                floats += 1
            elif not shapes.floats[t] and ints < len(self.int_args):
                out.append(self.int_args[ints])
                ints += 1
            else:
                stack += 1
                out.append(-stack)
        return out

    def results(self, shapes: Shapes, types: list[int]) -> list[int]:
        """The registers that a function's results are in."""
        out: list[int] = []
        ints = floats = 0
        for t in types:
            if shapes.floats[t]:
                out.append(self.float_results[floats])
                floats += 1
            else:
                out.append(self.int_results[ints])
                ints += 1
        return out
