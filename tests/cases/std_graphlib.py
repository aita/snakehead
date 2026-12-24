# SPDX-License-Identifier: MIT
"""graphlib from typed code: its signatures' types hold (CPython's own tests of it are run by
tests/cpython_lib_test.py)."""
from typing import Any

from graphlib import CycleError, TopologicalSorter
from snakehead.types import narrow


def order(graph: dict[str, Any]) -> list[str]:
    ts = TopologicalSorter(graph)
    out: list[str] = []
    ts.prepare()
    while ts.is_active():
        ready = ts.get_ready()
        for node in sorted([narrow(str, n) for n in ready]):
            out.append(node)
        ts.done(*ready)
    return out


def main() -> None:
    print(order({"D": ["B", "C"], "C": ["A"], "B": ["A"]}))
    try:
        order({"a": ["b"], "b": ["a"]})
    except CycleError as e:
        print(type(e).__name__, narrow(str, e.args[0]))
    ts = TopologicalSorter({"x": ["y"]})
    ts.add("z", "x")
    for n in ts.static_order():
        print(narrow(str, n))
    try:
        ts.add("late")
    except ValueError as e:
        print(e)


if __name__ == "__main__":
    main()
