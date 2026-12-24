"""Keys whose __hash__ or __eq__ raises, or changes the dict, in dicts that several threads use: the
dict is as it was, its lock is free again, and each thread gets its own exception."""

from dataclasses import dataclass
from threading import Event, Thread


class Key:
    def __init__(self, n: int, bad: str = "") -> None:
        self.n = n
        self.bad = bad

    def __hash__(self) -> int:
        if self.bad == "hash":
            raise ValueError(f"hash {self.n}")
        return self.n % 8

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Key):
            return False
        if self.bad == "eq" or other.bad == "eq":
            raise KeyError(f"eq {self.n + other.n}")
        return self.n == other.n


@dataclass(frozen=True)
class Pair:
    a: int
    b: int


D: dict[Key, int] = {}
T: dict[int | Pair, str] = {}


def attempt(k: int, key: Key) -> str:
    try:
        if k == 0:
            return str(D[key])
        if k == 1:
            D[key] = 1
        elif k == 2:
            return str(D.get(key))
        elif k == 3:
            return str(key in D)
        elif k == 4:
            return str(D.pop(key, -1))
        elif k == 5:
            del D[key]
        elif k == 6:
            return str(D.setdefault(key, 5))
        elif k == 7:
            D[key] += 1
        elif k == 8:
            D.update({key: 3})
        elif k == 9:
            return str(D.pop(key, None))
        return "done"
    except (KeyError, ValueError) as e:
        return f"{type(e).__name__} {e}"


def fail(start: Event, out: list[str]) -> None:
    start.wait()
    seen: dict[str, int] = {}
    for _ in range(60):
        for k in range(10):
            for bad in ("hash", "eq"):
                r = f"{k} {bad} {attempt(k, Key(1000, bad))}"
                seen[r] = seen.get(r, 0) + 1
    out.extend(sorted(seen))


def work(start: Event, first: int, out: list[str]) -> None:
    start.wait()
    wrong = 0
    for i in range(1500):
        k = Key(first + i % 40 * 8 + 1)
        D[k] = i
        T[Pair(k.n, 2)] = str(i)
        if D.get(Key(k.n)) != i or T[Pair(k.n, 2)] != str(i):
            wrong += 1
        if i % 3 == 0:
            if D.pop(Key(k.n), -1) != i:
                wrong += 1
            del T[Pair(k.n, 2)]
    out.append(str(wrong))


def main() -> None:
    D[
        Key(0)
    ] = 0  # (the one key that the bad ones are compared with: it is never removed)
    T[0] = "zero"
    start = Event()
    outs: list[list[str]] = [[] for _ in range(4)]
    ts = [
        Thread(target=fail, args=(start, outs[0])),
        Thread(target=fail, args=(start, outs[1])),
    ]
    ts += [
        Thread(target=work, args=(start, 10_000, outs[2])),
        Thread(target=work, args=(start, 20_000, outs[3])),
    ]
    for t in ts:
        t.start()
    start.set()
    for t in ts:
        t.join()
    for line in outs[0]:
        print(line)
    print(outs[0] == outs[1], outs[2], outs[3], len(D), len(T))


main()
