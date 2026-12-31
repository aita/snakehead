# SPDX-License-Identifier: MIT
"""An open list (runtime/include/snakehead/lock.hpp, "Open"; runtime/src/threads.cpp: take_back, wait_for_uses, WaitsHere;
docs/design/threads-gc.md section 17), and how it is closed, as a model: every interleaving of its steps, on the machine of
lend_model_test.py.

    python tests/open_model_test.py

An open list shows its length, and its elements are stored with no lock. Who wants more closes it: takes the lock's word, hides the
length, asks every other thread to pass a safe point, and waits until each has, or waits itself. Checked:

- while who closed the list works on all of it nobody stores to it: not one who saw its length before either;
- every store is there at the end;
- every state leads to the end: threads that close what the others use do not wait for each other for ever.

Then the same with one line of the protocol left out at a time, each of which some scenario has to find.
"""

from __future__ import annotations

import sys

from lend_model_test import Code, Regs, explore

OPEN, HELD, FREE = "open", "held", "free"
MUTANTS = {
    "the wait for the others": "no-wait",
    "the length hidden": "not-hidden",
    "the length hidden before the others are asked": "asked-first",
    "a look at who waits as well": "no-waiters",
    "the order of a wait's end and what comes after it": "early-out",
    "the order of a blocked call's end and what comes after it": "early-back",
    "a look at a host's thread that collects between its entries": "no-collectors",
    "a safe point said only when it was asked for before it": "says-ahead",
}


def wait_ends(code: Code, me: str, flag: str, early: bool) -> None:
    code += [("store" if early else "swap", flag + me, 0)]


def lock(code: Code, name: str, xs: str, me: str, others: str, mutant: str) -> None:
    """The lock of the list xs taken by a thread, which closes the list if it is open (lock_wait, take_back)."""
    code += [
        ("swap", "waits" + me, 1),
        ("label", f"{name}:look"),
        ("load", "word", "word" + xs),
        ("if", lambda r: r["word"] == HELD, f"{name}:look"),
        ("cas", "word" + xs, lambda r: r["word"], HELD, "ok"),
        ("if", lambda r: not r["ok"], f"{name}:look"),
        ("if", lambda r: r["word"] == FREE, f"{name}:mine"),
    ]
    hide: Code = [] if mutant == "not-hidden" else [("swap", "shown" + xs, 0)]
    # (the World's lock is held while it asks)
    ask: Code = [
        ("label", f"{name}:asks"), ("load", "asked", "asked"), ("cas", "asked", lambda r: r["asked"], lambda r: r["asked"] + 1, "ok"),
        ("if", lambda r: not r["ok"], f"{name}:asks"), ("set", "mine", lambda r: r["asked"] + 1),
    ]
    code += ask + hide if mutant == "asked-first" else hide + ask
    if mutant != "no-wait":
        for o in others:
            code += [("label", f"{name}:{o}"), ("load", "p", "passed" + o), ("if", lambda r: r["p"] >= r["mine"], f"{name}:{o}:past"),
                     ("load", "p", "blocked" + o), ("if", lambda r: r["p"] == 0, f"{name}:{o}:there")]
            if mutant != "no-collectors":
                code += [("load", "p", "collects" + o), ("if", lambda r: r["p"] == 1, f"{name}:{o}:there")]
            code += [("if", lambda r: True, f"{name}:{o}:past"), ("label", f"{name}:{o}:there")]
            if mutant != "no-waiters":
                code += [("load", "p", "waits" + o), ("if", lambda r: r["p"] == 1, f"{name}:{o}:past")]
            code += [("if", lambda r: True, f"{name}:{o}"), ("label", f"{name}:{o}:past")]
    code += [("label", f"{name}:mine")]
    wait_ends(code, me, "waits", mutant == "early-out")


def store(code: Code, name: str, xs: str, at: str, v: int, me: str, others: str, mutant: str) -> None:
    """xs[at] = v: with no lock where the list shows its length."""
    code += [("load", "n", "shown" + xs), ("if", lambda r: r["n"] == 0, f"{name}:long"), ("store", at, v), ("if", lambda r: True, f"{name}:done"),
             ("label", f"{name}:long")]
    lock(code, name, xs, me, others, mutant)
    code += [("store", at, v), ("swap", "word" + xs, FREE), ("label", f"{name}:done")]


def safe_point(code: Code, me: str, mutant: str) -> None:
    by = 1 if mutant == "says-ahead" else 0
    code += [("load", "asked", "asked"), ("store", "passed" + me, lambda r: r["asked"] + by)]


def whole(code: Code, name: str, xs: str, a: str, b: str, me: str, others: str, mutant: str) -> None:
    """An operation on all of the list: both elements, looked at twice."""
    lock(code, name, xs, me, others, mutant)
    code += [("load", "a", a), ("load", "b", b), ("load", "a2", a), ("same", "a", "a2"), ("load", "b2", b), ("same", "b", "b2"), ("swap", "word" + xs, FREE)]


def scenarios(mutant: str) -> dict[str, tuple[list[Code], Regs]]:
    """For each: the threads, and what the elements are to be at the end. (A thread that has ended is in no list: `blocked`.)"""

    def ended(code: Code, me: str) -> Code:
        return [*code, ("swap", "blocked" + me, 1)]

    user: Code = []
    store(user, "0", "x", "a", 1, "1", "2", mutant)
    safe_point(user, "1", mutant)
    store(user, "1", "x", "b", 1, "1", "2", mutant)
    closer: Code = []
    whole(closer, "c", "x", "a", "b", "2", "1", mutant)

    waiting: Code = [("swap", "waits1", 1)]   # (for another lock, say)
    wait_ends(waiting, "1", "waits", mutant == "early-out")
    store(waiting, "0", "x", "a", 1, "1", "2", mutant)

    calling: Code = [("swap", "blocked1", 1)]
    wait_ends(calling, "1", "blocked", mutant == "early-back")
    store(calling, "0", "x", "a", 1, "1", "2", mutant)

    late: Code = []
    safe_point(late, "1", mutant)
    store(late, "0", "x", "a", 1, "1", "2", mutant)

    each: list[Code] = []
    for me, o, xs, at in (("1", "2", "x", "a"), ("2", "1", "y", "c")):
        code: Code = []
        lock(code, "own", xs, me, o, mutant)
        code += [("store", at, 1), ("swap", "word" + xs, FREE)]
        each.append(code)

    second: Code = []
    whole(second, "d", "x", "a", "b", "3", "12", mutant)
    third: Code = []
    whole(third, "c", "x", "a", "b", "2", "13", mutant)
    beside: Code = []
    store(beside, "0", "x", "a", 1, "1", "23", mutant)
    # a host's thread outside its entries, in a step of the collector: it looks at the list with no lock if the word says it is open
    collecting: Code = [("swap", "blocked1", 1), ("swap", "collects1", 1), ("load", "word", "wordx"), ("if", lambda r: r["word"] != OPEN, "not"),
                        ("load", "a", "a"), ("load", "a2", "a"), ("same", "a", "a2"), ("label", "not"), ("swap", "collects1", 0)]
    longer: Code = []
    lock(longer, "c", "x", "2", "1", mutant)
    longer += [("store", "a", 1), ("swap", "wordx", FREE)]
    return {
        "a collector between two entries": ([collecting, ended(longer, "2")], {"a": 1}),
        "stores and an operation on all": ([ended(user, "1"), ended(closer, "2")], {"a": 1, "b": 1}),
        "after a wait": ([ended(waiting, "1"), ended(closer, "2")], {"a": 1}),
        "after a blocked call": ([ended(calling, "1"), ended(closer, "2")], {"a": 1}),
        "after a safe point": ([ended(late, "1"), ended(closer, "2")], {"a": 1}),
        "each closes its own": ([ended(each[0], "1"), ended(each[1], "2")], {"a": 1, "c": 1}),
        "two who close it": ([ended(beside, "1"), ended(third, "2"), ended(second, "3")], {"a": 1}),
    }


def run(threads: list[Code], wanted: Regs) -> tuple[int, str]:
    memory: Regs = {"asked": 0, "c": 0}
    for xs in "xy":
        memory |= {"word" + xs: OPEN, "shown" + xs: 2}
    for me in "123":
        memory |= {"passed" + me: 0, "waits" + me: 0, "blocked" + me: 0, "collects" + me: 0}
    # (each reads at its end what is to be there: when all have ended the last one sees all)
    checked = [[*code, ("barrier",), *(("load", "end " + at, at) for at in wanted)] for code in threads]

    def at_end(regs: list[Regs]) -> str:
        lost = [at for at, v in wanted.items() if all(r["end " + at] != v for r in regs)]
        return f"a store that is gone: {lost}" if lost else ""

    return explore(checked, 0, at_end, memory)


def main() -> int:
    ok = True
    for name, scenario in scenarios("").items():
        n, bad = run(*scenario)
        print(f"{name}: {n} states, {bad or 'nothing wrong'}")
        ok = ok and not bad
    for what, mutant in MUTANTS.items():
        found = {name: bad for name, scenario in scenarios(mutant).items() if (bad := run(*scenario)[1])}
        print(f"without {what}: " + ("; ".join(f"{name}: {bad}" for name, bad in found.items()) or "NOT FOUND"))
        ok = ok and bool(found)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
