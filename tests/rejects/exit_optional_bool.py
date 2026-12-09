# error: 9:5: __exit__ returning a bool | None is not supported yet: write -> bool
from types import TracebackType


class Quiet:
    def __enter__(self) -> "Quiet":
        return self

    def __exit__(self, et: type[BaseException] | None, e: BaseException | None, tb: TracebackType | None) -> bool | None:
        if isinstance(e, KeyError):
            return True
        return None


with Quiet():
    print("in")
with Quiet():
    raise KeyError("k")
print("swallowed")
try:
    with Quiet():
        raise ValueError("v")
except ValueError as x:
    print("passed on", x)
