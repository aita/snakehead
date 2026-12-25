# SPDX-License-Identifier: MIT
"""Runs the port of a part of the checker of bodies on what the compiler's was asked, and compares what it gives: its HIR,
or its error, and the state it leaves (tests/checker_replay_test.py).

    run_replay.py LIST

LIST is a file of paths of the files compiler/ocaml/tests/crossings wrote, one a line. A question is `same`, `not ported` or
`differs`; a line says why for each of the last two."""

from __future__ import annotations

import sys

from base.hostio import read_text
from base.json_value import parse
from hir import hir
from hir.hir_same import Same
from semantic.check_match import check_match
from semantic.check_replay import Crossing, Differs, Replay, ReplayReader, asked_stmt, difference
from semantic.check_state import BodyState, Report
from syntax.pyast import Match, SourceError


class NotPorted(Exception):
    def __init__(self, what: str) -> None:
        super().__init__(what)
        self.what = what


def answer(knot: Replay, body: BodyState, c: Crossing) -> list[hir.Stmt]:
    """What the parts ported give."""
    if c.what != "match":
        raise NotPorted(c.what)
    match asked_stmt(c).s:
        case Match(subject, cases):
            return check_match(knot, body, c.loc, subject, cases)
        case _:
            raise NotPorted("a statement that is no match")


def shown(e: SourceError | None) -> str:
    return "no error" if e is None else f"{e.loc.line}:{e.loc.col}: {e.text}"


def run(reader: ReplayReader, c: Crossing) -> str:
    """Why the part's answer is another than the compiler's, or ""."""
    knot = Replay(reader, c)
    body = reader.body(c.before, Report())
    try:
        got = answer(knot, body, c)
    except SourceError as e:
        return "" if shown(e) == shown(c.gave.error) else f"error {shown(e)}, not {shown(c.gave.error)}"
    except Differs as d:
        return d.text
    if c.gave.error is not None:
        return f"no error, not {shown(c.gave.error)}"
    if knot.next < len(c.asks):
        return f"asks {knot.next} questions, not {len(c.asks)}"
    same = Same()
    if not same.block(got, c.gave.block):
        return same.where
    state = difference(body, reader.body(c.after, Report()))
    return "" if state == "" else f"leaves another state: {state}"


def main() -> None:
    sys.setrecursionlimit(100_000)
    if len(sys.argv) != 2:
        print("usage: run_replay.py LIST")
        sys.exit(2)
    counts = {"same": 0, "not ported": 0, "differs": 0}
    errors = 0
    asked = 0
    for path in read_text(sys.argv[1]).splitlines():
        reader = ReplayReader(parse(read_text(path)))
        for c in reader.crossings:
            asked += len(c.asks)
            if c.gave.error is not None:
                errors += 1
            why = ""
            result = "same"
            try:
                why = run(reader, c)
                if why != "":
                    result = "differs"
            except NotPorted as e:
                why = e.what
                result = "not ported"
            counts[result] += 1
            if result != "same":
                print(f"{path}:{c.loc.line}:{c.loc.col}: {c.what}: {result}: {why}")
    total = ", ".join([f"{n} {what}" for what, n in counts.items()])
    print(f"{total}; {errors} of them errors; {asked} questions of the part to the others")
    if counts["differs"] > 0:
        sys.exit(1)


if __name__ == "__main__":
    main()
