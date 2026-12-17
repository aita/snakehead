"""Eager freeing (docs/design/integers.md section 7) in jobs: each job runs on its own heap, and
a big integer is given back only to the heap of the thread that made it. Big arguments are
copied into the job's heap, and the totals a job returns, built from values given back at every
step, are copied into the caller's (send()): both come back whole."""
from concurrent.futures import InterpreterPoolExecutor

def total(k: int, n: int) -> int:
    s = 0
    p = 2**90 * k
    for i in range(n):
        s = s + p * (i + 1)
        s = s - (i + 1)
    return s


def main() -> None:
    ex = InterpreterPoolExecutor()
    futures = [ex.submit(total, 2**70 + k, 20000) for k in range(1, 9)]
    whole = 0
    for f in futures:
        r = f.result()
        whole = whole + r
        print(r % 1000000007)
    print(whole)
    ex.shutdown()


if __name__ == "__main__":
    main()
