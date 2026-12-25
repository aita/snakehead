"""assert_never() where the tests of a bool leave nothing: match, if and not, of a union with bool too."""
from __future__ import annotations

from typing import assert_never


def matched(b: bool) -> int:
    match b:
        case True:
            return 1
        case False:
            return 0
        case _:
            assert_never(b)


def tested(b: bool) -> int:
    if b:
        return 1
    elif not b:
        return 0
    else:
        assert_never(b)


def not_first(b: bool) -> str:
    if not b:
        return "no"
    if b:
        return "yes"
    assert_never(b)


def none_first(b: bool | None) -> int:
    match b:
        case None:
            return 2
        case True:
            return 1
        case False:
            return 0
        case _:
            assert_never(b)


def none_last(b: bool | None) -> int:
    match b:
        case True:
            return 1
        case False:
            return 0
        case None:
            return 2
        case _:
            assert_never(b)


def among(b: bool | float | str) -> str:
    match b:
        case True:
            return "yes"
        case False:
            return "no"
        case str():
            return b
        case float():
            return str(b + 1)
        case _:
            assert_never(b)


class Switch:
    def __init__(self, on: bool) -> None:
        self.on = on

    def text(self) -> str:
        if self.on:
            return "on"
        elif not self.on:
            return "off"
        else:
            assert_never(self.on)


def main() -> None:
    for b in (True, False):
        print(matched(b), tested(b), not_first(b), none_first(b), none_last(b), among(b), Switch(b).text())
    print(none_first(None), none_last(None), among(2.5), among("s"))


main()
