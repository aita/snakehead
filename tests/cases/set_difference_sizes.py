# s -= t with t much larger than s: the elements of the intersection are discarded, in its order.
class K:
    def __init__(self, x: int, h: int) -> None:
        self.x = x
        self.h = h

    def __hash__(self) -> int:
        LOG.append(1000 + self.x)
        return self.h

    def __eq__(self, o: object) -> bool:
        if isinstance(o, K):
            LOG.append(self.x * 100 + o.x)
            return self.x == o.x
        return False


LOG: list[int] = []


def main() -> None:
    for n in [15, 16, 17, 24, 33]:
        for m in [2, 3, 4]:
            for spread in [1, 2, 5]:
                s = {K(i, i % spread) for i in range(m)}
                t = {K(i, i % spread) for i in range(1, n)}
                LOG.clear()
                s -= t
                print(len(s), LOG)
                LOG.clear()
                s = {K(i, i % spread) for i in range(m)}
                LOG.clear()
                t -= s
                print(len(t), LOG)


main()
