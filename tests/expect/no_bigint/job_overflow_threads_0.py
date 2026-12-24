# expect: OverflowError: the int of this float does not fit in 64 bits
# expect-not: went on
# expect-env: SNAKEHEAD_MAX_WORKERS=0
"""A conversion to an int of 64 bits that does not fit, inside a job: result() raises its OverflowError again in
the caller, with the job run on the caller's thread (0) or a worker (2)."""
from concurrent.futures import InterpreterPoolExecutor

pool = InterpreterPoolExecutor()


def convert(x: float) -> int:
    return int(x)


def main() -> None:
    j = pool.submit(convert, 2.0**70)
    print(j.result())
    print("went on")


if __name__ == "__main__":
    main()
