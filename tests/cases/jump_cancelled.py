"""A return, break or continue that a finally cancels by raising, the exception caught
around it, or suppressed by a with block's __exit__: the function goes on after the except
clause or the with block, as in CPython (the flag the jump set is cleared), in a plain
function and in a generator."""
from collections.abc import Iterator
from types import TracebackType


class Stop(Exception):
    pass


def fail() -> None:
    raise Stop()


def gen() -> Iterator[int]:
    for i in range(2):
        try:
            try:
                yield i
                return
            finally:
                fail()
        except Stop:
            print("caught", i)
    yield 5


def gen_continue() -> Iterator[int]:
    for i in range(2):
        try:
            try:
                yield i
                if i < 5:
                    continue
            finally:
                fail()
        except Stop:
            print("continue caught", i)
        yield i * 10


def plain() -> int:
    for i in range(2):
        try:
            try:
                if i < 5:
                    return i
            finally:
                fail()
        except Stop:
            print("plain caught", i)
    return 7


def loop_break() -> int:
    n = 0
    for i in range(3):
        try:
            try:
                n += 1
                if i < 5:
                    break
            finally:
                fail()
        except Stop:
            print("break caught", i)
    return n


class Swallow:
    def __enter__(self) -> None:
        pass

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> bool:
        print("swallowed", exc is not None)
        return True


def with_return() -> int:
    for i in range(2):
        with Swallow():
            try:
                if i < 5:
                    return i
            finally:
                fail()
        print("after with", i)
    return 9


def with_break() -> int:
    n = 0
    for i in range(3):
        with Swallow():
            try:
                n += 1
                if i < 5:
                    break
            finally:
                fail()
    return n


def gen_with() -> Iterator[int]:
    for i in range(2):
        with Swallow():
            try:
                yield i
                if i < 5:
                    return
            finally:
                fail()
        print("gen after with", i)
    yield 8


def gen_with_continue() -> Iterator[int]:
    for i in range(2):
        with Swallow():
            try:
                yield i
                continue
            finally:
                fail()
        yield i * 100


def main() -> None:
    for g in gen():
        print("gen", g)
    for g in gen_continue():
        print("gen_continue", g)
    print("plain", plain())
    print("loop_break", loop_break())
    print("with_return", with_return())
    print("with_break", with_break())
    for g in gen_with():
        print("gen_with", g)
    for g in gen_with_continue():
        print("gen_with_continue", g)


if __name__ == "__main__":
    main()
