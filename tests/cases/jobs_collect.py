"""Jobs that allocate enough for collections while they run: what the caller holds is there after (with the mini
collector, a job is run at once, in the caller's heap)."""
from concurrent.futures import InterpreterPoolExecutor


class N:
    def __init__(self, v: int) -> None:
        self.v = v
        self.name = f"n{v}"


def work(n: int) -> int:
    t = 0
    for i in range(n):
        t += len([i, i + 1, i + 2])
        t += N(i).v % 2
    return t


def main() -> None:
    keep = [N(i) for i in range(200)]
    with InterpreterPoolExecutor(2) as ex:
        fs = [ex.submit(work, 20000) for _ in range(3)]
        rs = [f.result() for f in fs]
    print(rs, sum(k.v for k in keep), keep[7].name, all(k.name == f"n{k.v}" for k in keep))


if __name__ == "__main__":
    main()
