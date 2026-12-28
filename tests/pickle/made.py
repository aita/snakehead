# SPDX-License-Identifier: MIT
"""The values whose streams tests/pickle_test.py damages: CPython alone runs this."""
from __future__ import annotations

from typing import Any

from shapes import Group, Key, Late, Node, Row, Vec, Watch


def made() -> list[Any]:
    root = Node("root")
    child = Node("child")
    child.parent = root
    child.any = root
    root.children.append(child)
    root.late.rows.append(Row(7, "seven"))
    keys: Any = {Key("k", Vec(1.0, 2.0)): 1, Key("l", Vec(1.0, 3.0)): [Late(4, "four")]}
    watch = Watch()
    late = Node("late")
    watch.seen = [None, late]
    late.any = [watch.seen, {watch: 1, Watch(): 2}, [{watch: 3}]]
    return [watch, [{Watch(): 1, watch: 2}, late], Group([3, 4], [late]), root, child, Late(1), Key("k", Vec(0.5, 1.5)), [Late(1), Late(1)], keys, Row(1, "one"), Vec]
