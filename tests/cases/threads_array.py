from array import array
from threading import Event, Thread

shared = array("I")
floats = array("d", [0.0] * 8)
ready = Event()


def add(n: int, k: int) -> None:
    ready.wait()
    for i in range(n):
        shared.append(k)
        floats[k] += 1.0
        if i % 10 == 9:
            shared.extend([k] * 3)
            shared.extend(array("I", [k]))


def shuffle(n: int) -> None:
    ready.wait()
    for i in range(n):
        shared.reverse()
        shared.byteswap()
        shared.byteswap()
        shared.append(0)
        part = shared[-4:]
        if len(part) > 4 or len(shared.tolist()) == 0 or len(repr(shared)) < 5:
            print("torn")


def take(n: int, out: list[int]) -> None:
    ready.wait()
    done = 0
    while done < n:
        try:
            out.append(shared.pop())
            done += 1
        except IndexError:
            pass


def main() -> None:
    out: list[int] = []
    ts = [Thread(target=add, args=(500, k)) for k in range(4)]
    ts.append(Thread(target=take, args=(1000, out)))
    for t in ts:
        t.start()
    ready.set()
    for t in ts:
        t.join()
    rest = shared.tolist() + out
    print(len(rest), [rest.count(k) for k in range(4)], floats)
    del shared[:]
    t = Thread(target=shuffle, args=(300,))
    u = Thread(target=shuffle, args=(300,))
    t.start()
    u.start()
    t.join()
    u.join()
    print(len(shared), min(shared))


if __name__ == "__main__":
    main()
