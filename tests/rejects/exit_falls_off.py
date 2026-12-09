# error: 9:5: __exit__ can reach its end without returning a bool
from types import TracebackType


class Quiet:
    def __enter__(self) -> "Quiet":
        return self

    def __exit__(self, et: type[BaseException] | None, e: BaseException | None, tb: TracebackType | None) -> bool:
        if isinstance(e, KeyError):
            return True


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
