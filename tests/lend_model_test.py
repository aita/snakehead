# SPDX-License-Identifier: MIT
"""An object's lock lent to a thread, and taken back (runtime/include/snakehead/lock.hpp: use_lent, leave_lent, lock_drop;
runtime/src/threads.cpp: lend, take_back; docs/design/threads-gc.md section 14), as a model: every interleaving of its steps.

    python tests/lend_model_test.py

A step is one access of memory. Each thread's stores wait in a buffer of its own and reach the memory later, in their order, as on
x86-64; an atomic read-modify-write waits until its thread's buffer is empty, and the system's barrier empties all of them.
The object is two words that every change raises together. Checked, for each of the scenarios below:

- no two threads are in the middle of an operation on the object;
- a read without the lock that counts saw both words of one moment;
- every change is there at the end, and every state leads to the end: nobody who sleeps for the lock is forgotten;
- two threads that each change an object and then read the other's: one of them sees the other's change, as before locks were lent.

Then the same with one line of the protocol left out at a time, each of which some scenario has to find.
(Not in the model: the looser order of ARM64, and a cycle that marks, which begins and ends with every thread out of its operations.)
"""

from __future__ import annotations

import sys
from collections.abc import Callable
from typing import Any

FREE, HELD, WAITED, LENT = "free", "held", "waited", "lent"
Regs = dict[str, Any]
# An instruction: its kind and what it needs. The values may be functions of the thread's registers.
Code = list[tuple[Any, ...]]

MUTANTS = {
    "take_back: the system's barrier": "no-barrier",
    "take_back: the wait for the operation under way": "no-wait",
    "use_lent: the second look at the word": "no-second-look",
    "leave_lent: the order of the object's stores and the end": "early-end",
    "take_back: a count that no read has seen": "old-count",
    "lend: the count kept in the note": "no-note",
    "lock_wait: that others may sleep, said by who takes the lock back": "forgotten",
}


def take(code: Code, name: str, mutant: str) -> None:
    """lock_acquire: the lock taken, or taken back from whom it was lent to. The word's count is then in `count`."""
    code += [
        ("label", f"{name}:look"),
        ("load", "word", "word"),
        ("if", lambda r: r["word"][0] == LENT, f"{name}:lent"),
        ("if", lambda r: r["word"][0] != FREE, f"{name}:look"),
        ("cas", "word", lambda r: r["word"], lambda r: (HELD, r["word"][1]), "ok"),
        ("if", lambda r: not r["ok"], f"{name}:look"),
        ("set", "count", lambda r: r["word"][1]),
        ("if", lambda r: True, f"{name}:mine"),
        ("label", f"{name}:lent"),
        ("cas", "word", (LENT, 0), (HELD, 0), "ok"),
        ("if", lambda r: not r["ok"], f"{name}:look"),
        ("load", "count", "note"),
    ]
    if mutant != "old-count":
        code += [("set", "count", lambda r: r["count"] + 1)]
    if mutant != "no-barrier":
        code += [("barrier",)]
    if mutant != "no-wait":
        code += [("label", f"{name}:wait"), ("load", "in", "in"), ("if", lambda r: r["in"] == 1, f"{name}:wait")]
    code += [("label", f"{name}:mine")]


def take_or_sleep(code: Code, name: str, mutant: str) -> None:
    """The same by a thread that goes to sleep where it finds the lock held (lock_wait's second loop)."""
    lent = HELD if mutant == "forgotten" else WAITED
    code += [
        ("label", f"{name}:look"),
        ("load", "word", "word"),
        ("if", lambda r: r["word"][0] == LENT, f"{name}:lent"),
        ("cas", "word", lambda r: r["word"], lambda r: (WAITED, r["word"][1]), "ok"),
        ("if", lambda r: not r["ok"], f"{name}:look"),
        ("set", "count", lambda r: r["word"][1]),
        ("if", lambda r: r["word"][0] == FREE, f"{name}:mine"),
        ("sleep", "word", lambda r: (WAITED, r["count"])),
        ("if", lambda r: True, f"{name}:look"),
        ("label", f"{name}:lent"),
        ("cas", "word", (LENT, 0), (lent, 0), "ok"),
        ("if", lambda r: not r["ok"], f"{name}:look"),
        ("load", "count", "note"),
        ("set", "count", lambda r: r["count"] + 1),
        ("barrier",),
        ("label", f"{name}:wait"),
        ("load", "in", "in"),
        ("if", lambda r: r["in"] == 1, f"{name}:wait"),
        ("label", f"{name}:mine"),
    ]


def operation(code: Code, changes: bool) -> None:
    code += [("begin",), ("load", "a", "a"), ("load", "b", "b")]
    if changes:
        code += [("store", "a", lambda r: r["a"] + 1), ("store", "b", lambda r: r["b"] + 1)]
    code += [("finish",)]


def leave(code: Code, changes: bool) -> None:
    by = 1 if changes else 0
    code += [("set", "count", lambda r: r["count"] + by), ("release", lambda r: (FREE, r["count"]))]


def owner(ops: list[bool], mutant: str) -> Code:
    """The first operation takes the lock and is lent it at its end; those after go on without it as long as they can."""
    code: Code = []
    for i, changes in enumerate(ops):
        if i > 0:
            code += [("load", "word", "word"), ("if", lambda r: r["word"][0] != LENT, f"{i}:long"), ("store", "in", 1)]
            if mutant != "no-second-look":
                code += [("load", "word", "word"), ("if", lambda r: r["word"][0] != LENT, f"{i}:gone")]
            if mutant == "early-end":
                code += [("begin",), ("store", "in", 0), ("load", "a", "a"), ("load", "b", "b"), ("store", "a", lambda r: r["a"] + 1),
                         ("store", "b", lambda r: r["b"] + 1), ("finish",)]
            else:
                operation(code, changes)
                code += [("store", "in", 0)]
            code += [("if", lambda r: True, f"{i}:done"), ("label", f"{i}:gone"), ("store", "in", 0), ("label", f"{i}:long")]
        take(code, str(i), mutant)
        operation(code, changes)
        by = 1 if changes else 0
        if i == 0:
            if mutant != "no-note":
                code += [("store", "note", lambda r, by=by: r["count"] + by)]
            code += [("cas", "word", lambda r: (HELD, r["count"]), (LENT, 0), "ok"), ("if", lambda r: r["ok"], f"{i}:done")]
            leave(code, changes)
        else:
            leave(code, changes)
        code += [("label", f"{i}:done")]
    return code


def other(ops: list[bool], mutant: str) -> Code:
    code: Code = []
    for i, changes in enumerate(ops):
        take(code, f"t{i}", mutant)
        operation(code, changes)
        leave(code, changes)
    return code


def sleeper(mutant: str) -> Code:
    code: Code = []
    take_or_sleep(code, "s", mutant)
    code += [("begin",), ("finish",)]
    leave(code, True)
    return code


def comes_between(mutant: str) -> Code:
    """The lock taken and let go of, which wakes one who sleeps, and taken again and lent before that one looks."""
    code: Code = []
    take(code, "first", mutant)
    leave(code, True)
    take(code, "again", mutant)
    code += [("store", "note", lambda r: r["count"]), ("cas", "word", lambda r: (HELD, r["count"]), (LENT, 0), "ok"), ("if", lambda r: r["ok"], "end")]
    leave(code, True)
    code += [("label", "end")]
    return code


def reader() -> Code:
    """One read without the lock, by a thread that nothing is lent to."""
    return [
        ("load", "word", "word"),
        ("if", lambda r: r["word"][0] != FREE, "out"),
        ("load", "a", "a"),
        ("load", "b", "b"),
        ("load", "after", "word"),
        ("if", lambda r: r["after"] != r["word"], "out"),
        ("same", "a", "b"),
        ("label", "out"),
    ]


def scenarios(mutant: str) -> dict[str, tuple[list[Code], int, Callable[[list[Regs]], str]]]:
    """For each: the threads, how often the object is changed, and what is wrong with the registers at the end."""
    fine: Callable[[list[Regs]], str] = lambda _: ""
    first = [*owner([True, True], mutant), ("load", "y", "y")]
    second: Code = [("swap", "y", 1)]
    take(second, "s", mutant)
    operation(second, False)
    leave(second, False)

    def order(regs: list[Regs]) -> str:
        return "neither of two threads saw the other's change" if regs[0]["y"] == 0 and regs[1]["a"] < 2 else ""

    return {
        "changes": ([owner([True, True, True], mutant), other([True, True], mutant)], 5, fine),
        "a third thread": ([owner([True, True], mutant), other([True], mutant), other([True], mutant)], 4, fine),
        "a read without the lock": ([owner([False, True], mutant), other([False], mutant), reader()], 1, fine),
        "two who sleep": ([comes_between(mutant), sleeper(mutant), sleeper(mutant)], 0, fine),
        "the order of two objects": ([first, second], 2, order),
    }


def explore(threads: list[Code], changes: int, at_end: Callable[[list[Regs]], str], memory: Regs | None = None) -> tuple[int, str]:
    """Every state there is: how many, and what is wrong with the first bad one ('': nothing). (With a memory of the caller's nothing
    is asked of a and b at the end.)"""
    labels = [{c[1]: i for i, c in enumerate(code) if c[0] == "label"} for code in threads]
    own = memory is not None
    memory = {"word": (FREE, 1), "note": 0, "in": 0, "a": 0, "b": 0, "y": 0, "asleep": (), **(memory or {})}
    names = list(memory)
    # (a state: each thread's place, registers, buffer and whether it is in an operation; the memory)
    start = (tuple((0, (), (), False) for _ in threads), tuple(memory.values()))
    after: dict[Any, list[Any]] = {}
    todo = [start]
    while todo:
        state = todo.pop()
        if state in after:
            continue
        ts, mem = state
        if sum(t[3] for t in ts) > 1:
            return len(after), "two threads are in an operation on the object"
        nexts = []
        for i, (pc, regs, buffer, inside) in enumerate(ts):

            def to(thread: Any, new: Any = mem, i: int = i) -> None:
                nexts.append(((*ts[:i], thread, *ts[i + 1 :]), new))

            def with_(name: str, value: Any, base: Any = mem) -> Any:
                return tuple(value if n == name else v for n, v in zip(names, base))

            if buffer:
                to((pc, regs, buffer[1:], inside), with_(*buffer[0]))
            if pc == len(threads[i]) or i in mem[names.index("asleep")]:
                continue
            r = dict(regs)
            kind, *args = threads[i][pc]

            def value(x: Any, r: Regs = r) -> Any:
                return x(r) if callable(x) else x

            def go(r: Regs = r, pc: int = pc + 1, buffer: Any = buffer, inside: bool = inside, new: Any = mem) -> None:
                to((pc, tuple(sorted(r.items(), key=lambda kv: kv[0])), buffer, inside), new)

            if kind == "label":
                go()
            elif kind == "set":
                go({**r, args[0]: value(args[1])})
            elif kind == "load":
                seen = next((v for n, v in reversed(buffer) if n == args[1]), mem[names.index(args[1])])
                go({**r, args[0]: seen})
            elif kind == "store":
                go(buffer=(*buffer, (args[0], value(args[1]))))
            elif kind == "swap":
                if not buffer:
                    go(new=with_(args[0], value(args[1])))
            elif kind == "release":   # (and who has slept longest is woken, if the word says that some do)
                if not buffer:
                    new = with_("word", value(args[0]))
                    asleep = mem[names.index("asleep")]
                    go(new=with_("asleep", asleep[1:], new) if mem[names.index("word")][0] == WAITED else new)
            elif kind == "sleep":   # (looked at with the lock of the word's bucket held, which waking takes as well)
                if not buffer:
                    asleep = mem[names.index("asleep")]
                    go(new=with_("asleep", (*asleep, i)) if mem[names.index(args[0])] == value(args[1]) else mem)
            elif kind == "cas":
                if not buffer:
                    ok = mem[names.index(args[0])] == value(args[1])
                    go({**r, args[3]: ok}, new=with_(args[0], value(args[2])) if ok else mem)
            elif kind == "barrier":
                new = mem
                for t in ts:
                    for name, v in t[2]:
                        new = with_(name, v, new)
                emptied = tuple((p, g, (), n) for p, g, _, n in ts)
                nexts.append(((*emptied[:i], (pc + 1, regs, (), inside), *emptied[i + 1 :]), new))
            elif kind == "if":
                go(pc=labels[i][args[1]] if value(args[0]) else pc + 1)
            elif kind == "begin":
                go(inside=True)
            elif kind == "finish":
                go(inside=False)
            elif kind == "same":
                if r[args[0]] != r[args[1]]:
                    return len(after), "a read that counts saw half of a change"
                go()
        after[state] = nexts
        if not nexts:
            if any(t[0] != len(code) for t, code in zip(ts, threads)):
                return len(after), "no way on"
            a, b = mem[names.index("a")], mem[names.index("b")]
            if not own and (a != changes or b != changes):
                return len(after), f"{changes} changes, and the object has {a} and {b}"
            if bad := at_end([dict(t[1]) for t in ts]):
                return len(after), bad
        todo += nexts
    before: dict[Any, list[Any]] = {s: [] for s in after}
    for s, nexts in after.items():
        for n in nexts:
            before[n].append(s)
    ends = [s for s, nexts in after.items() if not nexts]
    reach = set(ends)
    while ends:
        for s in before[ends.pop()]:
            if s not in reach:
                reach.add(s)
                ends.append(s)
    return len(after), "" if len(reach) == len(after) else "a state that never ends"


def main() -> int:
    ok = True
    for name, (threads, changes, at_end) in scenarios("").items():
        n, bad = explore(threads, changes, at_end)
        print(f"{name}: {n} states, {bad or 'nothing wrong'}")
        ok = ok and not bad
    for what, mutant in MUTANTS.items():
        found = {name: bad for name, scenario in scenarios(mutant).items() if (bad := explore(*scenario)[1])}
        print(f"without {what}: " + ("; ".join(f"{name}: {bad}" for name, bad in found.items()) or "NOT FOUND"))
        ok = ok and bool(found)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
