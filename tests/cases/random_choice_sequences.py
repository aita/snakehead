# random.choice() and choices() of a str, a tuple and a range.
import random

random.seed(3)
r = random.Random(4)
print(random.choice("abc"), random.choice((1, 2, 3)), random.choices("xyz", k=2), r.choice("ab"), r.choice(("a", "b")), r.choices((1, 2), weights=[1, 3], k=4))


def f() -> str:
    print("once")
    return "abc"


print(random.choice(f()), random.choice(range(5)), r.choices(range(3, 9), k=2))
print(random.choice(range(10**10)), random.choice(range(100, 5, -7)), random.choices(range(10**12), k=2), r.choices(range(0, 50, 5), [1] * 10, k=3))
try:
    print(random.choice(range(0)))
except IndexError as e:
    print(e)
