"""The host boundary (SPEC.md 5.2 B4, B5): a host function raising several classes, caught in
script code; a script override of a host virtual raising back into the host, which hands the
exception on to the script frame that called it; the host's own implementation raising at a
virtual call. The driver (boundary_run.cpp, run.py) runs each part under a host entry."""
from gate import Halt, Hook, Refused, check, hook, run_hook, steady


class Boom(Exception):
    pass


class Loud(Hook):
    """Overrides fire, and raises from it: the host's fire is not @noraise."""

    def fire(self, n: int) -> None:
        if n > 1:
            raise Boom(f"boom {n}")
        print("loud fired", n)


class Nested(Hook):
    """Raises Boom while it handles a KeyError of its own: Boom's __context__ is that KeyError,
    wherever the host hands Boom on."""

    def fire(self, n: int) -> None:
        try:
            raise KeyError(n)
        except KeyError:
            raise Boom(f"nested {n}")


class Calm(Hook):
    """Overrides score, which the host's stub claims @noraise: it raises nothing."""

    def score(self, n: int) -> int:
        return n * 2


def classes() -> None:
    for code in range(8):
        try:
            print("check", code, check(code))
        except ValueError as e:
            print("ValueError", e)
        except PermissionError as e:
            print("PermissionError", e, isinstance(e, OSError))
        except KeyError as e:
            print("KeyError", e)
        except Refused as e:
            print("Refused", e, isinstance(e, Exception))
        except Halt as e:
            print("Halt", type(e).__name__, isinstance(e, Exception))
        except RuntimeError as e:
            print("RuntimeError", e)


def overrides() -> None:
    hooks: list[Hook] = [hook(), Loud(), Calm(), steady()]
    for h in hooks:
        for n in (1, 2, -1):
            try:
                h.fire(n)
                print("fired", n)
            except Boom as e:
                print("caught Boom", e)
            except Refused as e:
                print("caught Refused", e)
        print("score", h.score(3))


def outer(h: Hook, n: int) -> None:
    run_hook(h, n)
    print("after run_hook", n)


def handed_on() -> None:
    outer(Loud(), 1)
    try:
        outer(Loud(), 5)
    except Boom as e:
        print("handed on", e)
    try:
        outer(Calm(), -3)   # the host's own fire raises inside run_hook's entry: its outcome
    except Refused as e:
        print("handed on", e)
    try:
        raise ValueError("outer")
    except ValueError:
        try:
            outer(Nested(), 4)
        except Boom as e:
            print("handed on", e, "context", repr(e.__context__))


def uncaught() -> None:
    outer(Loud(), 7)


def refused_finally() -> None:
    try:
        check(4)
    finally:
        print("finally ran")
    print("not reached")


def halted() -> None:
    check(5)
