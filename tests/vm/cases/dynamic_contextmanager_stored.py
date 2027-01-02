# snakehead: mode=python
# a @contextmanager method in a program that stores attributes by names it makes as it runs
from collections.abc import Iterator
from contextlib import contextmanager


class State:
    def __init__(self, strict: bool) -> None:
        self.strict = strict

    @contextmanager
    def strict_set(self, value: bool) -> Iterator[None]:
        saved = self.strict
        self.strict = value
        try:
            yield
        finally:
            self.strict = saved


def set_flags(o, names):
    for name in names:
        setattr(o, name, True)


def get(o, name):
    return getattr(o, name)


s = State(False)
with s.strict_set(True):
    print(s.strict)
print(s.strict)
set_flags(s, ["strict"])
print(get(s, "strict"))
with get(s, "strict_set")(False):
    print(s.strict)
