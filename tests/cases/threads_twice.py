"""One operation is one question (SPEC.md 5.3 T7): the runtime's functions that need a container's length
and its elements, while another thread makes it longer, shorter and empty. Each gives the answer of
some moment. And a dict whose key's __eq__ or __hash__ shares it; a bytearray in a field and in a
module variable changed in place by several threads."""
import math
import threading
from threading import Event, Thread


class Box:
    def __init__(self) -> None:
        self.words: list[str] = []
        self.nums: list[int] = []
        self.floats: list[float] = []
        self.raw = bytearray()
        self.stop = False
        self.began = Event()


class Key:
    def __init__(self, n: int) -> None:
        self.n = n

    def __hash__(self) -> int:
        return self.n % 3

    def __eq__(self, other: object) -> bool:
        if len(SHARES) > 0:
            HELD.append(SHARES.pop())
        return isinstance(other, Key) and self.n == other.n


class Value:
    def __init__(self, xs: list[int]) -> None:
        self.xs = xs


BOX = Box()
RAW = bytearray()
LOCK = threading.Lock()
SHARES: list[dict[Key, Value]] = []
HELD: list[dict[Key, Value]] = []


def change(box: Box) -> None:
    k = 0
    while not box.stop:
        k += 1
        box.words.extend(["word", "another word", "x"] * (k % 9))
        box.nums.extend([k % 100 + 1] * (k % 30))
        box.floats.extend([1.0] * (k % 30))
        if k % 3 == 0:
            box.words.clear()
            box.nums.clear()
            box.floats.clear()
        else:
            while len(box.nums) > 5:
                box.nums.pop()
        box.began.set()


def key_of(n: int) -> int:
    return -n


def joined(words: list[str], rounds: int) -> int:
    bad = 0
    for _ in range(rounds):
        text = ",".join(words)
        for part in text.split(","):
            if part not in ("", "word", "another word", "x"):
                bad += 1
    return bad


def extremes(nums: list[int], rounds: int) -> int:
    bad = 0
    for _ in range(rounds):
        try:
            if not 1 <= min(nums, key=key_of) <= 100:
                bad += 1
            if not 1 <= max(nums, key=key_of) <= 100:
                bad += 1
            if not 1 <= min(nums) <= 100:
                bad += 1
        except ValueError:
            pass
        if not 1 <= min(nums, key=key_of, default=1) <= 100:
            bad += 1
        if not 1 <= max(nums, default=1) <= 100:
            bad += 1
    return bad


def collected(nums: list[int], floats: list[float], rounds: int) -> int:
    bad = 0
    for _ in range(rounds):
        for n in sorted(set(nums) | set(frozenset(nums))):
            if not 1 <= n <= 100:
                bad += 1
        for n in reversed(nums):
            if not 1 <= n <= 100:
                bad += 1
        for a, b in zip(nums, iter(nums)):
            if not (1 <= a <= 100 and 1 <= b <= 100):
                bad += 1
        s = sum(floats, 0.0) + math.fsum(floats)
        if s < 0 or s != int(s):
            bad += 1
        if sorted(nums) and not 1 <= sorted(nums + [1])[0] <= 100:
            bad += 1
    return bad


def grow(box: Box, n: int) -> None:
    for _ in range(n):
        box.raw += b"ab"


def grow_global(n: int) -> None:
    global RAW
    for _ in range(n):
        RAW += b"abc"


def take_out(xs: list[Key], n: int) -> None:
    for _ in range(n):
        xs.remove(Key(1))


def main() -> None:
    changer = Thread(target=change, args=(BOX,))
    changer.start()
    BOX.began.wait()
    print(joined(BOX.words, 150), extremes(BOX.nums, 150), collected(BOX.nums, BOX.floats, 100))
    BOX.stop = True
    changer.join()

    for n in range(3):
        d: dict[Key, Value] = {Key(0): Value([0]), Key(3): Value([3])}
        SHARES.append(d)
        v = d.setdefault(Key(6), Value([6]))
        v.xs.append(n)
        d.setdefault(Key(6), Value([7])).xs.append(n)
    readers = [Thread(target=lambda: print(sum(each.xs[-1] for held in HELD for each in held.values())))]
    for t in readers:
        t.start()
    for t in readers:
        t.join()
    print(len(HELD), [len(held) for held in HELD])

    alias = BOX.raw
    top = RAW
    ts = [Thread(target=grow, args=(BOX, 1000)) for _ in range(3)] + [Thread(target=grow_global, args=(1000,)) for _ in range(3)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(len(BOX.raw), len(alias), len(RAW), len(top))

    keys = [Key(1) for _ in range(300)]
    HELD.append({k: Value([]) for k in keys[:1]})
    shared: list[list[Key]] = [keys]
    ts = [Thread(target=take_out, args=(shared[0], 100)) for _ in range(3)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(len(keys))


if __name__ == "__main__":
    main()
