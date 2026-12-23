"""An except clause's `as` name that is also a local: read where no clause that ran on can have
unbound it (each pass of the loop assigns it again), and a narrowing that
holds on after a with statement whose __exit__ swallows nothing."""


class Quiet:
    def __enter__(self) -> None:
        pass

    def __exit__(self, t: object, v: object, tb: object) -> None:
        print("exit")


class Swallow:
    def __enter__(self) -> None:
        pass

    def __exit__(self, t: object, v: object, tb: object) -> bool:
        return True


class Node:
    def __init__(self, v: int) -> None:
        self.v = v


def assigned_each_pass(words: list[str]) -> None:
    for w in words:
        e = ValueError("before " + w)
        print(e)
        try:
            print(int(w))
        except ValueError as e:
            print("caught", e)


def quiet(n: Node | None) -> int:
    with Quiet():
        assert n is not None
    return n.v


def swallowed(n: Node | None) -> int:
    if n is None:
        return -1
    with Swallow():
        raise ValueError("lost")
    return n.v


assigned_each_pass(["1", "x"])
print(quiet(Node(4)))
print(swallowed(Node(5)), swallowed(None))
