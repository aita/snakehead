# SPDX-License-Identifier: MIT
"""The stop of all threads and the two ends of a wait (runtime/src/threads.cpp: enter_blocked, leave_blocked, stop_world,
help_blocked; docs/design/threads-gc.md section 3), as a model: every interleaving of their steps.

    python tests/stop_model_test.py

A step is one operation on what the threads share, in the one order of the sequentially consistent operations.
Three threads: one that works on its heap, blocks and comes back, twice; one that marks the first one's region while
that is blocked (a claim), and comes to a safe point; one that stops the others and collects. Checked in every state:

- no thread touches its heap while the stop's collection runs, or while its region is claimed;
- no state is a dead end: from each, some thread can go on until all are through.

Then the same with one line of the protocol left out at a time, each of which has to be found.
"""

from __future__ import annotations

import sys
from collections.abc import Iterator
from typing import NamedTuple

RUN, STOPPED, BLOCKED, CLAIMED = "running", "stopped", "blocked", "claimed"
WORKER, HELPER, STOPPER = 0, 1, 2


class S(NamedTuple):
    pc: tuple[str, str, str]
    state: tuple[str, str]  # the worker's and the helper's
    left: tuple[int, int, int]  # rounds
    lock: int  # who has the World's lock (-1: nobody)
    stopping: bool
    collecting: bool  # the stop's collection is under way
    told: bool  # the one who waits for the others to stop is woken


MUTANTS = {
    "enter: the stop's flag not read": "deaf-enter",
    "leave: the stop's flag not read after the exchange": "deaf-leave",
    "leave: a store where the compare-exchange is": "blind-leave",
    "leave: not put back to blocked": "no-put-back",
    "stop: the flag written after the states are read": "late-flag",
    "claim: a store where the compare-exchange is": "blind-claim",
    "claim: not waited for": "claim-ignored",
}


def steps(s: S, mutant: str) -> Iterator[S]:
    """The states one step of one thread leads to."""

    def go(t: int, pc: str, **new: object) -> S:
        return s._replace(pc=(*s.pc[:t], pc, *s.pc[t + 1 :]), **new)  # type: ignore[arg-type]

    def state(t: int, to: str) -> tuple[str, str]:
        return (to, s.state[1]) if t == 0 else (s.state[0], to)

    free = s.lock == -1

    # -- the worker: work, enter_blocked, blocked, leave_blocked
    pc = s.pc[WORKER]
    if pc == "work":
        yield go(0, "enter", state=state(0, BLOCKED))
        if (
            s.stopping and free
        ):  # a safe point (one lets a stop wait for ever only if it never comes to one)
            yield go(0, "stopped", state=state(0, STOPPED), told=True)
    elif pc == "stopped":
        if not s.stopping and free:
            yield go(0, "work", state=state(0, RUN))
    elif (
        pc == "enter"
    ):  # (the flag read: under a stop the lock is taken to tell the one who waits)
        if mutant == "deaf-enter" or not s.stopping or free:
            yield go(
                0, "blocked", told=s.told or (s.stopping and mutant != "deaf-enter")
            )
    elif pc == "blocked" and s.left[0] == 1 and s.pc[STOPPER] != "end":
        pass   # (the second wait is for something that the stopper does after its stops)
    elif pc == "blocked":
        if mutant == "blind-leave":
            yield go(0, "left", state=state(0, RUN))
        elif s.state[0] == BLOCKED:
            yield go(0, "left", state=state(0, RUN))
        else:
            yield go(0, "leave slowly")
    elif pc == "left":
        yield go(0, "leave slowly" if s.stopping and mutant != "deaf-leave" else "back")
    elif pc == "leave slowly":
        if free:
            put_back = s.state[0] == RUN and mutant != "no-put-back"
            yield go(
                0,
                "wait",
                state=state(0, BLOCKED) if put_back else s.state,
                told=s.told or s.stopping,
            )
    elif (
        pc == "wait"
    ):  # (the condition looked at with the lock held, which waiting lets go)
        if (
            free
            and not s.stopping
            and (s.state[0] != CLAIMED or mutant == "claim-ignored")
        ):
            yield go(0, "back", state=state(0, RUN))
    elif pc == "back":
        yield go(
            0,
            "work" if s.left[0] > 1 else "end",
            left=(s.left[0] - 1, *s.left[1:]),
            state=s.state if s.left[0] > 1 else state(0, STOPPED),
            told=s.told or s.left[0] == 1,
        )  # (an ended thread leaves the list)

    # -- the helper: help_blocked, then a safe point
    pc = s.pc[HELPER]
    if pc == "look":
        if free:
            yield go(1, "claim" if s.state[0] == BLOCKED else "let go", lock=1)
    elif pc == "claim":
        if s.state[0] == BLOCKED or mutant == "blind-claim":
            yield go(1, "marking", state=state(0, CLAIMED), lock=-1)
        else:
            yield go(1, "let go")
    elif pc == "marking":
        if free:
            yield go(1, "safe point", state=state(0, BLOCKED))
    elif pc == "let go":
        yield go(1, "safe point", lock=-1)
    elif pc == "safe point":
        if not s.stopping:
            yield go(
                1,
                "look" if s.left[1] > 1 else "end",
                left=(s.left[0], s.left[1] - 1, s.left[2]),
                state=s.state if s.left[1] > 1 else state(1, STOPPED),
                told=s.told or s.left[1] == 1,
            )
        elif free:
            yield go(1, "stopped", state=state(1, STOPPED), told=True)
    elif pc == "stopped":
        if not s.stopping and free:
            yield go(1, "safe point", state=state(1, RUN))

    # -- the stopper: stop_world, the collection, resume_world
    pc = s.pc[STOPPER]
    if pc == "ask":
        if free:
            yield go(2, "first", lock=2, stopping=mutant != "late-flag")
    elif pc == "first":
        yield (
            go(2, "second")
            if s.state[0] != RUN
            else go(2, "again", lock=-1, told=False)
        )
    elif pc == "second":
        yield (
            go(2, "collect", lock=-1, stopping=True, collecting=True)
            if s.state[1] != RUN
            else go(2, "again", lock=-1, told=False)
        )
    elif pc == "again":  # (asleep; the lock was let go of in the same step)
        if free and s.told:
            yield go(2, "first", lock=2)
    elif pc == "collect":
        if free:
            yield go(
                2,
                "ask" if s.left[2] > 1 else "end",
                stopping=False,
                collecting=False,
                left=(*s.left[:2], s.left[2] - 1),
            )


def wrong(s: S) -> str:
    """What must not be, or ''."""
    at_work = s.pc[WORKER] in ("work", "back")
    if s.collecting and at_work:
        return "the worker is at its heap while the stop's collection runs"
    if s.collecting and s.pc[HELPER] == "marking":
        return "a region is marked by the helper and by the stop at once"
    if at_work and s.pc[HELPER] == "marking":
        return "the worker is at its heap while the helper marks it"
    return ""


def explore(mutant: str = "") -> tuple[int, str]:
    """Every state there is: how many, and what is wrong with the first bad one ('': nothing)."""
    start = S(("work", "look", "ask"), (RUN, RUN), (2, 2, 2), -1, False, False, False)
    after: dict[S, list[S]] = {}
    todo = [start]
    while todo:
        s = todo.pop()
        if s in after:
            continue
        if bad := wrong(s):
            return len(after), bad
        after[s] = list(steps(s, mutant))
        todo += after[s]
    # which states can come to the end: backwards from it
    before: dict[S, list[S]] = {s: [] for s in after}
    for s, nexts in after.items():
        for n in nexts:
            before[n].append(s)
    ends = [s for s in after if s.pc == ("end", "end", "end")]
    reach = set(ends)
    while ends:
        for s in before[ends.pop()]:
            if s not in reach:
                reach.add(s)
                ends.append(s)
    for s in after:
        if s not in reach:
            return len(after), f"no way on from {s}"
    return len(after), ""


def main() -> int:
    n, bad = explore()
    print(f"the protocol: {n} states, {bad or 'nothing wrong'}")
    ok = not bad
    for what, mutant in MUTANTS.items():
        n, bad = explore(mutant)
        print(f"without {what}: {bad or 'NOT FOUND'}")
        ok = ok and bad != ""
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
