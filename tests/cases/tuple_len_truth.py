"""len() and bool() of fixed tuples: their length is known, as mypy types them."""


def main() -> None:
    p = (1, "a", 2.5)
    q = ()
    print(len((1, 2)), bool(()), bool((1,)), len(p), bool(p), len(q), bool(q), len(()), bool((p, p)))


main()
