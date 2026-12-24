# random: the same sequences as CPython's for the same int seed, from the module's functions and
# from a Random of one's own.
import random
from random import Random, choice, randint, shuffle


class Card:
    def __init__(self, n: int) -> None:
        self.n = n


def floats(xs: list[float]) -> str:
    return " ".join(repr(x) for x in xs)


def shared(seed: int) -> None:
    random.seed(seed)
    print(floats([random.random() for _ in range(5)]))
    print([random.getrandbits(k) for k in [0, 1, 7, 31, 32, 33, 64, 65, 200]])
    print([randint(1, 6) for _ in range(12)], [random.randint(-10**30, 10**30) for _ in range(3)])
    print([random.randrange(10) for _ in range(8)], [random.randrange(5, 50, 7) for _ in range(6)],
          [random.randrange(20, -20, -3) for _ in range(6)], random.randrange(10**25))
    xs = list(range(20))
    shuffle(xs)
    print(xs, choice(xs), choice(["a", "b", "c"]), choice([Card(1), Card(2)]).n)
    print(random.sample(range(100), 5), random.sample(range(30), 25), random.sample(list("abcdefgh"), 3),
          random.sample("snakehead", 4), random.sample(range(10), 0), random.sample((5, 6, 7), 3))
    print(random.choices(["x", "y", "z"], k=10), random.choices([1, 2, 3], [1, 5, 2], k=12),
          random.choices([1, 2, 3], cum_weights=[0.1, 0.9, 1.0], k=8), random.choices([4]))
    weights = [3, 1]
    print(random.choices("AB".split("|"), k=2), random.choices(["h", "t"], weights, k=8))
    print(random.randbytes(0), random.randbytes(13))
    print(floats([random.uniform(1, 10), random.uniform(5.5, -5.5), random.triangular(),
                  random.triangular(10, 20), random.triangular(0, 10, 9), random.triangular(2, 2)]))
    print(floats([random.gauss() for _ in range(5)] + [random.gauss(10, 2.5), random.normalvariate(),
                  random.normalvariate(5, 0.1), random.lognormvariate(0, 0.5)]))
    print(floats([random.expovariate(), random.expovariate(3.5), random.vonmisesvariate(0, 4),
                  random.vonmisesvariate(1, 0), random.paretovariate(2.5), random.weibullvariate(1, 1.5)]))
    print(floats([random.gammavariate(a, 2) for a in [0.3, 1.0, 2.7, 9.0]] + [random.betavariate(2, 3),
                  random.betavariate(0.5, 0.5)]))


def binomial(seed: int) -> None:
    random.seed(seed)
    print([random.binomialvariate(n, p) for n, p in [(1, 0.5), (10, 0.3), (10, 0.9), (1000, 0.4), (100, 0.0),
                                                     (100, 1.0), (10**6, 0.5)] for _ in range(4)])
    print(Random(seed).binomialvariate(), Random(seed).binomialvariate(50))
    try:
        random.binomialvariate(-1)
    except ValueError as e:
        print(e)


def own(seed: int) -> None:
    r = Random(seed)
    s = Random(seed + 1)
    print(floats([r.random() for _ in range(3)] + [s.random()]), r.getrandbits(100), r.randint(0, 99),
          r.randrange(1, 100, 2))
    xs = [1, 2, 3, 4, 5, 6, 7]
    r.shuffle(xs)
    print(xs, r.choice(xs), r.sample(range(50), 6), r.choices(xs, k=4), r.randbytes(5))
    print(floats([r.uniform(0, 1), r.gauss(), r.gauss(), r.normalvariate(), r.expovariate(2),
                  r.betavariate(1, 1), r.triangular(1, 2)]))
    total = 0.0
    for _ in range(3000):   # past several turns of the generator's state
        total += r.random()
    print(repr(total), r.getrandbits(32))
    r.seed(seed)
    print(repr(r.random()))


def errors() -> None:
    random.seed(1)
    for case in range(8):
        try:
            if case == 0:
                random.randrange(0)
            elif case == 1:
                random.randrange(5, 5)
            elif case == 2:
                random.randrange(1, 10, 0)
            elif case == 3:
                randint(3, 2)
            elif case == 4:
                random.sample(range(3), 4)
            elif case == 5:
                random.choices([1, 2], [1], k=1)
            elif case == 6:
                random.choices([1, 2], [0, 0], k=1)
            else:
                random.getrandbits(-1)
        except ValueError as e:
            print(e)
    try:
        empty = [1]
        empty.pop()
        choice(empty)
    except IndexError as e:
        print(e)


for seed in [0, 1, 42, -42, 2**32 - 1, 2**32, 2**63, 2**64 + 5, 10**40]:
    shared(seed)
    own(seed)
    binomial(seed)
errors()
random.seed()
a = random.random()
random.seed()
print(a != random.random(), Random().random() != Random().random())
