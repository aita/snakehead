# expect: OverflowError: integer overflow
# expect-not: job overflow handled
# expect-env: SNAKEHEAD_JOB_THREADS=0
"""An int's overflow inside a job stays uncaught when result() raises it again in the caller
(C1, until C9), with the job run on the caller's thread (0) or a worker (2)."""
from snakehead import jobs


def mul(a: int, b: int) -> int:
    return a * b


def main() -> None:
    j = jobs.submit(mul, 2**62, 8)
    try:
        print(j.result())
    except OverflowError:
        print("job overflow handled")


if __name__ == "__main__":
    main()
