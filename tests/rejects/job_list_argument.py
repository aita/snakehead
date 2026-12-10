# error: 12:28: submit(): parameter xs of total is a list[int], which is not sendable (it can be changed): a job takes ints, floats, bools, strs, None, fixed-width numbers, Enums, and tuples and unions of them, copied into its heap; pass a copy of the data in one of these (a tuple of a list's items)
from concurrent.futures import InterpreterPoolExecutor

pool = InterpreterPoolExecutor()


def total(xs: list[int]) -> int:
    return sum(xs)


def main() -> None:
    j = pool.submit(total, [1, 2, 3])
    print(j.result())
