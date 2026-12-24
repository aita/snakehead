"""d.pop(key, None) of a shared dict is one operation: each entry goes to one of the threads that ask."""

from threading import Event, Thread


class Node:
    def __init__(self, v: int) -> None:
        self.v = v


NUMBERS: dict[int, int] = {}
NODES: dict[str, Node] = {}
MORE: dict[str, Node | None] = {"none": None}


def take(start: Event, out: list[int]) -> None:
    start.wait()
    got = 0
    s = 0
    for i in range(3000):
        n = NUMBERS.pop(i, None)
        if n is not None:
            got += 1
            s += n
        node = NODES.pop(f"k{i}", None)
        if node is not None:
            got += 1
            s += node.v
        MORE.pop("absent", None)
    out.append(got)
    out.append(s)


def main() -> None:
    for i in range(3000):
        NUMBERS[i] = 2 * i
        NODES[f"k{i}"] = Node(i)
    start = Event()
    outs: list[list[int]] = [[] for _ in range(4)]
    ts = [Thread(target=take, args=(start, out)) for out in outs]
    for t in ts:
        t.start()
    start.set()
    for t in ts:
        t.join()
    print(
        sum([out[0] for out in outs]),
        sum([out[1] for out in outs]),
        len(NUMBERS),
        len(NODES),
        len(MORE),
    )


if __name__ == "__main__":
    main()
