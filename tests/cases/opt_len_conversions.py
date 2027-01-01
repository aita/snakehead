# len() of a comprehension whose elements convert ints (compiler/ocaml/src/opt/fuse_prints.ml): CPython's errors


def tried(k: int, xs: list[int]) -> str:
    try:
        if k == 0:
            return str(len([float(x) for x in xs]))
        if k == 1:
            return str(len([x * 1.0 for x in xs]))
        if k == 2:
            return str(len([x / 3 for x in xs]))
        if k == 3:
            return str(len([str(x) for x in xs]))
        if k == 4:
            return str(len([f"<{x}>" for x in xs]))
        if k == 5:
            return str(sum([float(x) for x in xs], 0.0))
        return str(len([x + 1 for x in xs]))
    except OverflowError as e:
        return "OverflowError " + str(e)
    except ValueError as e:
        return "ValueError " + str(e)[:40]


def main() -> None:
    for k in range(7):
        print(k, tried(k, [1, 2]), tried(k, [3, 10**5000]))


if __name__ == "__main__":
    main()
