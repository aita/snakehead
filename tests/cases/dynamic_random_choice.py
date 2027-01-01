# snakehead: mode=python
# random.choice() and choices() of a str, a tuple, a range or bytes whose type the compiler does not know.
import random


def go(xs):
    r = random.Random(4)
    try:
        print(r.choice(xs), r.choices(xs, k=3), r.sample(list(xs), 2))
    except (TypeError, IndexError, KeyError, ValueError) as e:
        print(type(e).__name__)


for xs in ("abc", (1, 2), [1, "b", None], range(9), {1, 2}, "", b"ab"):
    go(xs)
    random.seed(1)
    if xs:
        try:
            print(random.choice(xs))
        except TypeError as e:
            print(e)
one = ["x"]
print(random.choice(one) is one[0], random.choice((4,)), random.choice("z"))


class Tens:
    def __len__(self):
        return 3

    def __getitem__(self, i):
        return i * 10


def show(f, *a, k=None):
    random.seed(1)
    try:
        print(f(*a) if k is None else f(*a, k=k))
    except (TypeError, IndexError, KeyError, ValueError) as e:
        print(type(e).__name__, e)


for f in (random.choice, lambda xs: random.Random(1).choice(xs)):
    for xs in (Tens(), {0: "a", 1: "b"}, {"a": 1}, 5, None, "", [], range(10**10)):
        show(f, xs)
show(random.choices, "", k=2)
show(random.choices, Tens(), k=2)
show(random.choices, range(10**12), k=2)
show(random.choices, [1, 2], 3)
show(random.choices, [1, 2], [1], k=1)
show(random.choices, "ab", [1, 9], k=5)
print(random.Random(2).choices("ab", [1, 9], k=5))
for xs in (range(10**9), "abcdef", (1, 2, 3), {1, 2}, {1: 2}, 3):
    show(random.sample, xs, 3)
print(random.Random(2).sample(range(10**9), 3))
