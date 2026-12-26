# A constant past 62 bits is one int of the program, also where an operation on the way to it passes 64 bits: storing it
# in a loop allocates nothing (a build with --stress tests that).
TOP = 2**63 - 1
LOW = -(2**63)


class Held:
    def __init__(self) -> None:
        self.n = 0
        self.xs = [0, 0]

    def turn(self) -> None:
        self.n = 2**63 - 1
        self.xs[0] = 2**64 - 2**63 - 5
        self.xs[1] = 1 - 2**63


def main() -> None:
    h = Held()
    local = 0
    for _ in range(1000):
        h.turn()
        local = 2**62 + 2**61
    print(h.n, h.xs, local, TOP, LOW, TOP + 1, h.n == TOP, 2**63 - 2)


main()
