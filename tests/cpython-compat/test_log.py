# SPDX-License-Identifier: MIT
"""snakehead.log under CPython: what the compiler refuses when compiling and this side raises, and the values of the
standard library's classes that compiled code has not yet. What both sides do: tests/cases/log_*.py."""
import sys
import unittest
from collections import defaultdict
from decimal import Decimal
from pathlib import Path, PurePosixPath
from typing import Any, NamedTuple
from uuid import UUID

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "cpython-compat"))

from snakehead import log  # noqa: E402


class Pair(NamedTuple):
    a: int


class LogTest(unittest.TestCase):
    def values(self, **values: object) -> dict[str, Any]:
        with log.capture() as cap:
            log.info("m", **values)
        return cap.records[0].values

    def test_keys_of_a_record_are_refused(self) -> None:
        for key in ("time", "level", "logger", "msg", "file", "line", "func", "thread", "span", "trace_id", "span_id", "duration_ms"):
            for call in (lambda **v: log.info("m", **v), lambda **v: log.bind(**v), lambda **v: log.logger("x", **v), lambda **v: log.debug("off", **v)):
                with self.assertRaises(ValueError):
                    call(**{key: 1})

    def test_values_without_an_order_or_with_other_keys(self) -> None:
        bads: list[object] = [{1, 2}, frozenset(), {1: 2}, [{3}], {"a": {None: 1}}]
        for bad in bads:
            with self.assertRaises(TypeError):
                log.info("m", x=bad)
            log.debug("a record that is off converts nothing", x=bad)

    def test_the_standard_library(self) -> None:
        got = self.values(a=Decimal("1.50"), b=PurePosixPath("/a/b"), c=UUID(int=5))
        self.assertEqual(got, {"a": "1.50", "b": "/a/b", "c": "00000000-0000-0000-0000-000000000005"})

    def test_subclasses_are_shown_by_their_repr(self) -> None:
        d: defaultdict[str, int] = defaultdict(int)
        self.assertEqual(self.values(p=Pair(1), d=d), {"p": "Pair(a=1)", "d": "defaultdict(<class 'int'>, {})"})

    def test_a_logger_is_not_changed_by_bind(self) -> None:
        a = log.bind(x=1)
        with log.capture() as cap:
            a.bind(y=2).info("b")
            a.info("a")
        self.assertEqual([r.values for r in cap.records], [{"y": 2, "x": 1}, {"x": 1}])


if __name__ == "__main__":
    unittest.main()
