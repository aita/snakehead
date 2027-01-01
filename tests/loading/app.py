"""importlib.import_module of modules that the program finds on sys.path while it runs: .py under CPython, the images
that `snakehead build --lib --vm` makes of them on the register VM (tests/loading_test.py compares the output)."""
from __future__ import annotations

import importlib
import sys
from typing import Any

import api

sys.path.insert(0, sys.argv[1])


class App:
    def __init__(self) -> None:
        self.names: list[str] = []
        self.found: dict[str, Any] = {}

    def add(self, name: str, f: Any) -> int:
        self.names.append(name)
        self.found[name] = f
        return len(self.names)


def message(e: Exception) -> str:
    return str(e).split(" (")[0]   # (the file's name after it is .py there and .shbc here)


def plugins() -> None:
    app = App()
    for name in ["hello", "maths", "pack", "pack.inner", "shapes", "optionals"]:
        m = importlib.import_module(name)
        print(m.__name__, m.register(app))
    print(app.names)
    for name in app.names:
        print(name, app.found[name](3))
    print(api.calls)


def attributes() -> None:
    hello = importlib.import_module("hello")
    print(hello is importlib.import_module("hello"), hello.COUNT)
    hello.COUNT = 41
    print(hello.bump(), hello.COUNT)
    hello.extra = [1, 2]
    print(hello.extra, hasattr(hello, "nothing"), getattr(hello, "nothing", 5), type(hello).__name__)
    c = hello.Greeter("x")
    print(c.greet(), c, isinstance(c, hello.Greeter), type(c).__name__)
    print([n for n in dir(hello) if n not in ("annotations", "Any", "api", "sys")])
    pack = importlib.import_module("pack")
    print(pack.inner.helper(1), importlib.import_module(".inner", "pack") is pack.inner)
    try:
        hello.nothing
    except AttributeError as e:
        print(e)


def errors() -> None:
    for bad in ["nowhere", "hello.sub", "fails", "fails", "needs", "pack.none", "", ".x"]:
        try:
            importlib.import_module(bad)
        except ImportError as e:
            print(type(e).__name__, message(e))
        except (ZeroDivisionError, ValueError, TypeError) as e:
            print(type(e).__name__, e)
    hello = importlib.import_module("hello")
    try:
        hello.raises()
    except Exception as e:
        print(isinstance(e, hello.Oops), type(e).__name__, e)
    try:
        hello.catches()
    except ValueError as e:
        print("value", e)


def cycles() -> None:
    one = importlib.import_module("one")
    print(one.go(2), sys.path == [sys.argv[1]] or len(sys.path) > 1)


plugins()
attributes()
errors()
cycles()
