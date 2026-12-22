# Unannotated parameters and return types, inferred from the calls and the returns: a
# parameter takes what its calls pass, a return type what the returns give (None where the
# body ends without one), a join of a str and None their union.
def add(a, b):
    return a + b


def fact(n):
    if n <= 1:
        return 1
    return n * fact(n - 1)


def find(xs, target):
    for i in range(len(xs)):
        if xs[i] == target:
            return i
    return None


def shout(s):
    print(s + "!")


def main() -> None:
    print(add(1, 2), fact(5))
    r = find([3, 4, 5], 4)
    if r is not None:
        print(r)
    shout("hi")
