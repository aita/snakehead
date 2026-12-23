"""Future[T] matched against a type parameter: a generic class and generic functions
that take a submit's Future infer T from it, as mypy does, with no annotation at the call; and
concurrent.futures's two names imported `as` others."""
from concurrent.futures import Future as F
from concurrent.futures import InterpreterPoolExecutor as IPE


class Holder[T]:
    def __init__(self, f: F[T]) -> None:
        self.f = f

    def get(self) -> T:
        return self.f.result()


def gather[T](fs: list[F[T]]) -> list[T]:
    return [f.result() for f in fs]


def one[T](f: F[T]) -> T:
    return f.result()


def sq(n: int) -> int:
    return n * n


def label(n: int) -> str:
    return "n" + str(n)


def main() -> None:
    with IPE(2) as ex:
        h = Holder(ex.submit(sq, 3))
        print(h.get())
        print(gather([ex.submit(sq, 1), ex.submit(sq, 2)]))
        print(one(ex.submit(label, 4)))
        hs = [Holder(ex.submit(label, i)) for i in range(3)]
        print([x.get() for x in hs])


if __name__ == "__main__":
    main()
