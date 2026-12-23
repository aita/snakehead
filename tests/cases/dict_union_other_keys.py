# d | e, d |= e and {**d, ...} of dicts whose keys are tuples.
def main() -> None:
    d = {(1, "a"): 1, (2, "b"): 2}
    e = {(2, "b"): 5, (3, "c"): 3}
    print(d | e, {**d, (9, "z"): 0, **e}, {**d})
    f = d
    f |= e
    print(d, f, e)
    xs = [d]
    xs[0] |= {(7, "q"): 7}
    print(d, len(xs[0]))


main()
