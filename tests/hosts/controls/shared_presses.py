"""Host functions that take the items of a list which other threads change meanwhile: a call sees
the list as it is at one moment."""

from threading import Event, Thread

from controls import find, sum, total

ONES: list[float] = []
WORDS: list[str] = []
NUMBERS: list[int] = []


def change(done: Event) -> None:
    for k in range(3000):
        ONES.extend([1.0] * 64)
        WORDS.extend(["w" + str(k % 10)] * 64)
        NUMBERS.extend([3] * 64)
        if k % 5 == 4:
            ONES.clear()
            WORDS.clear()
            NUMBERS.clear()
    done.set()


def call(done: Event, out: list[int]) -> None:
    torn = 0
    while not done.is_set():
        if int(total(ONES)) % 64 != 0:
            torn += 1
        if find(*WORDS) % 128 != 0:
            torn += 1
        if sum(0, *NUMBERS) % 192 != 0:
            torn += 1
        if sum(1, 1, *NUMBERS, 1) % 192 != 3:
            torn += 1
    out.append(torn)


def main() -> None:
    done = Event()
    outs: list[list[int]] = [[], []]
    ts = [Thread(target=call, args=(done, out)) for out in outs]
    ts.append(Thread(target=change, args=(done,)))
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(outs, len(ONES), len(WORDS), len(NUMBERS))


main()
