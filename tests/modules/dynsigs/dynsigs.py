# SPDX-License-Identifier: MIT
# snakehead: dynamic
# A typed module's functions, methods, properties and generators from dynamic code, called by name
# and as values: *args, lists of lists and of tuples, tuples of any length, optional ones
import sigs


def call(f, *a, **k):
    try:
        print(f(*a, **k))
    except TypeError as e:
        print("TypeError", e)


def main():
    print(sigs.join("a"), sigs.join("a", "b", "c"), sigs.join("a", *["x", "y"]))
    call(sigs.join, "a")
    call(sigs.join, "a", "b", "c")
    call(sigs.join)
    call(sigs.objects)
    call(sigs.objects, sigs.C(1), sigs.C(2))
    call(sigs.getopt, ["-v", "x"], "v", ())
    call(sigs.getopt, ["-v", "x"], "v", long=("verbose",))
    opts, rest = sigs.getopt(["-v", "x"], "v")
    print([opts, rest])
    found = sigs.options(["q"])
    for k, v in found:
        print(k, v)
    call(sigs.options, ["q", "r"])
    call(sigs.nested, [[1, 2], []])
    call(sigs.nested, xs=[])
    call(sigs.mixed, [(1, ["a"])])
    for x in (None, [], [3]):
        call(sigs.maybe, x)
    call(sigs.pair, None)
    call(sigs.pair, (1, "a"))
    call(sigs.words, ("a", "b"))
    call(sigs.words, ())
    call(sigs.level, "low")
    call(sigs.either, [1, "a"])
    c = [sigs.C(4)][0]
    call(c.pairs)
    call(c.pairs, (5, "m"))
    print(c.pairs((6, "x")), c.rows, c.words, c)
    print([sigs.Calls()][0].f(4))
    n = [sigs.named()][0]
    print(n, n.a, [n], n == sigs.named())
    for g in (sigs.lists, sigs.tuples):
        print(list(g()))


main()
