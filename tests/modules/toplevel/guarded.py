from types import TracebackType


class Oops(Exception):
    def __init__(self, why: str) -> None:
        super().__init__()
        self.why = why


class Box:
    def __init__(self, tag: str) -> None:
        self.tag = tag

    def __enter__(self) -> "Box":
        print("enter", self.tag)
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> None:
        print("exit", self.tag)


with Box("b") as OPENED:
    print("inside", OPENED.tag)
    TAG = OPENED.tag
try:
    raise Oops("bad")
except Oops as err:
    print("caught", err.why)
LAST = OPENED.tag + "!"
