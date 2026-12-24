"""What reads a whole list, set or dict that another thread changes sees it as it is at one moment
(SPEC.md 5.3 T7): 64 elements come at a time, and all go at once."""

from threading import Event, Thread

ONES: list[int] = []
WORDS: list[str] = []
BYTES: list[bytes] = []
KEYS: set[int] = set()
TABLE: dict[int, int] = {}


def change(done: Event) -> None:
    new = [str(i % 10) for i in range(64)]
    keys = KEYS
    for k in range(1500):
        ONES.extend([1] * 64)
        WORDS.extend(new)
        BYTES.extend([b"x"] * 64)
        keys |= {i for i in range(k % 5 * 64, k % 5 * 64 + 64)}
        TABLE.update({i: 1 for i in range(k % 5 * 64, k % 5 * 64 + 64)})
        if k % 5 == 4:
            ONES.clear()
            WORDS.clear()
            BYTES.clear()
            KEYS.clear()
            TABLE.clear()
    done.set()


def count(*items: int) -> int:
    return len(items)


def look(done: Event, torn: list[str]) -> None:
    none: list[int] = []
    no_keys: set[int] = set()
    no_table: dict[int, int] = {}
    while not done.is_set():
        more: list[int] = []
        more.extend(ONES)
        more += ONES
        sizes = [
            ("tuple", len(tuple(ONES))),
            ("list", len(list(ONES))),
            ("slice", len(ONES[:])),
            ("spread", count(*ONES)),
            ("display", len([*ONES])),
            ("add", len(ONES + none)),
            ("times", len(ONES * 1)),
            ("extend", len(more) if len(more) % 64 else 0),
            ("sorted", len(sorted(ONES))),
            ("sum", sum(ONES)),
            ("count", ONES.count(1)),
            ("copy", len(ONES.copy())),
            ("bytes", len(bytes(ONES))),
            ("bytearray", len(bytearray(ONES))),
            ("join", len("".join(WORDS))),
            ("join bytes", len(b"".join(BYTES))),
            ("repr", len(repr(ONES)) - 2 + 2 if ONES else 0),
            ("set", len(set(KEYS))),
            ("frozenset", len(frozenset(KEYS))),
            ("or", len(KEYS | no_keys)),
            ("keys", len(list(TABLE))),
            ("dict", len(dict(TABLE))),
            ("dict copy", len(TABLE.copy())),
            ("dict or", len(TABLE | no_table)),
        ]
        for name, n in sizes:
            if name == "repr":
                n = n // 3
            if n % 64 != 0:
                torn.append(name)


def main() -> None:
    done = Event()
    torn: list[str] = []
    ts = [Thread(target=look, args=(done, torn)) for _ in range(2)] + [Thread(target=change, args=(done,))]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(sorted(set(torn)))


main()
