"""One random.Random, and the module's own generator, drawn from by several threads: which thread gets
which number is open, and none gets an error."""

import random
from threading import Thread


def draw(rng: random.Random, out: list[bool]) -> None:
    fine = True
    for _ in range(4000):
        fine = fine and 0.0 <= rng.random() < 1.0 and 1 <= rng.randint(1, 6) <= 6
        fine = fine and 0.0 <= random.random() < 1.0
    out.append(fine)


def main() -> None:
    rng = random.Random(7)
    out: list[bool] = []
    ts = [Thread(target=draw, args=(rng, out)) for _ in range(4)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(out, 0.0 <= rng.random() < 1.0)


main()
