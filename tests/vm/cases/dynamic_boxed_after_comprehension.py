# snakehead: mode=python
# A typed list handed to dynamic code after a comprehension in the same statement: the temporary that holds it
class A:
    def __init__(self, n):
        self.n = n

    def __str__(self):
        return self.n


def f(x):
    return x.n if type(x) is A else x


f(1)
f([])


def joined(xs: list[A]) -> str:
    return ",".join(str(x) for x in xs) + " ".join(map(f, sorted(xs, key=str)))


def both(xs: list[A]) -> str:
    return "tmp_1" + "-".join([str(x) for x in xs]) + " ".join(map(f, sorted(xs, key=str))) + "".join(map(f, sorted(xs, key=str, reverse=True)))


print(joined([A("y"), A("x")]))
print(both([A("y"), A("x"), A("z")]))
