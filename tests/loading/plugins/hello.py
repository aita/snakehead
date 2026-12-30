"""A plug-in."""
from __future__ import annotations

import api
from api import note, ApiError

COUNT = 0


class Oops(Exception):
    pass


class Greeter:
    def __init__(self, name: str) -> None:
        self.name = name

    def greet(self) -> str:
        return f"hello {self.name}"

    def __repr__(self) -> str:
        return f"Greeter({self.name!r})"


def bump() -> int:
    global COUNT
    COUNT += 1
    return COUNT


def cube(x: int) -> int:
    note("cube", times=2)
    return x ** 3


def raises() -> None:
    raise Oops("no")


def catches() -> None:
    try:
        api.fail(3)
    except ApiError as e:
        print("caught", e, type(e).__name__)
    try:
        raise KeyError("k")
    except (ApiError, KeyError) as e:
        print("caught", repr(e))
    try:
        api.fail(4)
    except ZeroDivisionError:
        print("never")
    except api.ApiError:
        print("caught again")
    try:
        raise ValueError("on")
    except api.ApiError:
        print("never")


def register(app) -> int:
    b = api.Base(4)
    print("base", b.twice(), b.n, api.LIMIT)
    return app.add("cube", cube)
