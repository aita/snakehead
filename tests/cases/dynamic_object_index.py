# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A list, a tuple and a str of dynamic code indexed by an object with an __index__, read and written, and
# CPython's errors for what is no index.
class At:
    def __init__(self, n):
        self.n = n

    def __index__(self):
        print("at", self.n, end=" ")
        return self.n


def attempt(f):
    try:
        print(f())
    except (TypeError, IndexError) as e:
        print(type(e).__name__, e)


def pick(x):
    return x


def main() -> None:
    a = At(1)
    xs = [1, 2, 3]
    print([1, 2, 3][a])
    print(xs[a], "abc"[a], (4, 5)[a], xs[a:])
    xs[a] = 9
    xs[At(0)] += 5
    print(xs, xs[pick(2)], xs[pick(True)], "abc"[pick(-1)])
    attempt(lambda: xs[At(7)])
    attempt(lambda: xs[pick("a")])
    attempt(lambda: "abc"[pick(1.5)])
    attempt(lambda: [1, 2][pick(None)])


main()
