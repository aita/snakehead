# expect: OverflowError: integer overflow
# expect-not: job overflow handled
# expect-env: SNAKEHEAD_MAX_WORKERS=2
"""A conversion to int past 64 bits inside a job stays uncaught when result() raises it again in
the caller (C1, until C9), with the job run on the caller's thread (0) or a worker (2)."""
from concurrent.futures import InterpreterPoolExecutor

pool = InterpreterPoolExecutor()


def convert(x: float) -> int:
    return int(x)


def main() -> None:
    j = pool.submit(convert, 2.0**70)
    try:
        print(j.result())
    except OverflowError:
        print("job overflow handled")


if __name__ == "__main__":
    main()
