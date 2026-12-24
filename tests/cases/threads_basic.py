from threading import Condition, Event, Lock, RLock, Thread

items: list[int] = []
total: int = 0
lock = Lock()


def add(n: int, step: int) -> int:
    global total
    for i in range(n):
        items.append(i * step)
        with lock:
            total += step
    return n


def main() -> None:
    ts = [Thread(target=add, args=(1000, k)) for k in range(4)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(len(items), sum(items), total)
    print(ts[0].name, ts[0].is_alive())


if __name__ == "__main__":
    main()
