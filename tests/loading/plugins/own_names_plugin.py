from own_names import Dice, Node, total


class Own:
    def __init__(self):
        self._index = 5

    def _next(self):
        return "own"


def run(n):
    d = Dice()
    print(d._index, d._next(), [d.randrange(100) for _ in range(3)], n._index, n._next())
    d._index += 40
    n._index += 1
    o = Own()
    print(d._next(), total(n, d))
    k = Node(6)
    k._index = 9
    print(k._index, getattr(k, "_ind" + "ex"), hasattr(d, "_state"), hasattr(d, "_index_"))
    for x in (d, k, o):
        print(x._index, x._next())
