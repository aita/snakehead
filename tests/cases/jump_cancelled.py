"""A return, break or continue that a finally cancels by raising, the exception caught
around it: the function goes on after the except clause, as in CPython (the flag the jump
set is cleared), in a plain function and in a generator."""
from collections.abc import Iterator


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


def main() -> None:
    for g in gen():
        print("gen", g)
    for g in gen_continue():
        print("gen_continue", g)
    print("plain", plain())
    print("loop_break", loop_break())


if __name__ == "__main__":
    main()
