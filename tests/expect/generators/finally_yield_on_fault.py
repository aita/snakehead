# expect: During handling of the above exception, another exception occurred
"""A fault runs a generator's finally even when the finally has a yield: a fault cannot be
held at a yield, so the finally goes on to its end without suspending (CPython would hand
the value to the loop first). Here it faults again after its yield, which shows that it
went on: the second fault is reported with the first as its context."""
from collections.abc import Iterator


def numbers(xs: list[int]) -> Iterator[int]:
    try:
        for i in range(3):
            yield xs[i]
    finally:
        print("finally")
        yield -1
        print("after the yield", xs[5])


def main() -> None:
    for n in numbers([1, 2]):
        print(n)


if __name__ == "__main__":
    main()
