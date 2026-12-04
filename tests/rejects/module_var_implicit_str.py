# error: 9:1: K.__str__() reads module variable LATE, which is assigned only later
class K:
    def __str__(self) -> str:
        return str(LATE)


O = K()
# CPython raises NameError here: the f-string calls K.__str__, which reads LATE, assigned below
X = f"{O}"
LATE = 1


def main() -> None:
    print(X)


if __name__ == "__main__":
    main()
