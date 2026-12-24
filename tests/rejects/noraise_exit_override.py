# error: 22:5: use is claimed @noraise (line 20), but this may raise ValueError
from types import TracebackType

from snakehead.pragma import noraise


class CM:
    def __enter__(self) -> "CM":
        return self

    def __exit__(self, t: type[BaseException] | None, v: BaseException | None, tb: TracebackType | None) -> None:
        pass


class CM2(CM):
    def __exit__(self, t: type[BaseException] | None, v: BaseException | None, tb: TracebackType | None) -> None:
        raise ValueError("no exit")


@noraise
def use(c: CM) -> int:
    with c:
        return 1
