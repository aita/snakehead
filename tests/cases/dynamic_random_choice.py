# snakehead: dynamic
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
