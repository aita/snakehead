# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""send(None) is next() for a generator that is never sent a value: what it yields, what it returned, an error."""


def count(n):
    for i in range(n):
        yield i
    return "done"


def words():
    yield "a"
    yield 2.5


def fails():
    yield "one"
    raise ValueError("two")


def drive(g):
    while True:
        try:
            print(g.send(None))
        except StopIteration as e:
            print("stop", e.args)
            break
        except ValueError as e:
            print("error", e)


def main():
    drive(count(3))
    drive(count(0))
    drive(words())
    drive(fails())
    g = count(3)
    print(next(g), g.send(None), next(g))


main()
