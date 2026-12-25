# A range() counter's text before a call in one f-string: the counter's text is tested where it stands, also in
# the loop's second copy, for bounds past 64 bits.


def one(n: int) -> str:
    return f"{n}"


def two(a: list[int]) -> str:
    return f"{one(a[0])} {one(1)}"


def pieces(names: list[str], upto: int) -> list[str]:
    out: list[str] = []
    for i in range(upto):
        out.append(f"{i} {two([i, 2])}")
        out.append(str(i) + "/" + one(i))
        if f"{i}{one(i)}" == str(i) + two([i])[:1]:
            out.append(f"{one(i)}{i}{[i, len(names)]}{one(i + 1)}")
    return out


def main() -> None:
    names = ["a", "b"]
    for s in names:
        for i in range(len(names)):
            print(f"{s}/{i} {two([1])}")
            for j in range(i, len(s) + 1):
                print(f"{i}{j}", one(j), f"{j} {one(i)} {i}", [f"{k}:{one(k)}" for k in range(j)])
    print(pieces(names, 3))
    for i in range(2**64, 2**64 + 2):
        print(f"{i} {one(i)}")


main()
