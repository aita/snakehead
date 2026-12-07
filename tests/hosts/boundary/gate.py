"""The boundary test's host API under CPython: what gate.pyi describes (gate.cppm is the compiled
host). Refused and Halt are this host's own exceptions, as in gate.cppm."""
from collections.abc import Callable


class Refused(Exception):
    """The host's own exception under Exception."""


class Halt(BaseException):
    """The host's own exception under BaseException alone."""


def check(code: int) -> int:
    raises: dict[int, Callable[[], BaseException]] = {
        1: lambda: ValueError("bad value"),
        2: lambda: PermissionError("no entry"),
        3: lambda: KeyError("door"),
        4: lambda: Refused("refused at the gate"),
        5: lambda: Halt(),
        6: lambda: RuntimeError("an unknown class"),
    }
    if code in raises:
        raise raises[code]()
    return code * 10


class Hook:
    """A hook a script class may derive from."""

    def fire(self, n: int) -> None:
        if n < 0:
            raise Refused("a negative fire")
        print("hook fired", n)

    def score(self, n: int) -> int:
        if n < 0:   # (gate.cppm breaks its @noraise here on purpose: tests/expect/noraise_host)
            raise Refused("a negative score")
        return n


class Steady(Hook):
    """A host class overriding the claimed score."""

    def score(self, n: int) -> int:
        return n + 1


def hook() -> Hook:
    return Hook()


def steady() -> Steady:
    return Steady()


def run_hook(h: Hook, n: int) -> None:
    h.fire(n)
