# Names unpacked in a loop the compiler writes twice (a range whose counter may be a big int):
# each copy's assignments to them are of its own (the shadow stack's slots).


class Box:
    def __init__(self, n: int) -> None:
        self.n = n


def pick(boxes: list[Box], i: int) -> Box:
    return Box(boxes[i].n + 1)


def run(steps: int) -> int:
    boxes = [Box(1), Box(2), Box(3)]
    sets: list[set[int]] = [{1, 2}, {2, 3}, {3, 4}]
    total = 0
    for step in range(steps):
        a, b = sets[step % 3], sets[(step + 1) % 3]
        p, q = pick(boxes, step % 3), pick(boxes, 1)
        if step % 2 == 0:
            a |= b
            p = pick(boxes, 2)
        else:
            a ^= b
            q = pick(boxes, 0)
        for k in range(step % 4):
            x, y = Box(k), Box(step)
            x = Box(x.n + y.n)
            total += x.n
        total += len(a) + p.n * q.n
        boxes[step % 3] = p
    return total


def main() -> None:
    print(run(7))
    print(run(40))


if __name__ == "__main__":
    main()
