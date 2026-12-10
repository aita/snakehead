"""Lists ordered as CPython orders them: the first items that differ decide, else the lengths;
<, <=, >, >=, chains, sort(), sorted(), min() and max() of lists."""


def main() -> None:
    a = [1, 2]
    b = [1, 3]
    print(a < b, a <= b, a > b, a >= b, a < a, a <= a)
    print([1, 2] < [1, 2, 0], [2] > [1, 9, 9], ["b"] >= ["a", "z"], [1.5] < [2.0])
    print(max([a, b]), min(a, b), max(a, b, [0]), sorted([b, a]))
    xs = [["b"], ["a", "z"], ["a"]]
    xs.sort()
    print(xs, max(xs), min(xs, key=lambda x: len(x)), sorted(xs, reverse=True))
    print([[1], [2]] < [[1], [3]], a < b < [5], [1, 2] <= [1, 2] <= [1, 3])
    pairs = [[(2, "x")], [(1, "y"), (0, "z")]]
    print(sorted(pairs))


main()
