"""ba *= n and xs *= n of a shared object are one operation: no other thread's append is lost."""

from threading import Event, Thread


def add(start: Event, ba: bytearray, xs: list[int]) -> None:
    start.wait()
    for i in range(2000):
        ba.append(i % 256)
        xs.append(i)


def repeat(start: Event, ba: bytearray, xs: list[int]) -> None:
    start.wait()
    for _ in range(300):
        ba *= 1
        xs *= 1


def main() -> None:
    ba = bytearray()
    xs: list[int] = []
    start = Event()
    ts = [Thread(target=add, args=(start, ba, xs)) for _ in range(2)]
    ts += [Thread(target=repeat, args=(start, ba, xs)) for _ in range(2)]
    for t in ts:
        t.start()
    start.set()
    for t in ts:
        t.join()
    print(len(ba), sum([b for b in ba]), len(xs), sum(xs))


if __name__ == "__main__":
    main()
