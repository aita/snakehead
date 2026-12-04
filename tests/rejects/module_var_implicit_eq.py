# error: 9:1: K.__eq__() reads module variable LATE, which is assigned only later
class K:
    def __eq__(self, other: object) -> bool:
        return LATE > 0


O = K()
# CPython raises NameError here: == calls K.__eq__, which reads LATE, assigned below
X = O == O
LATE = 1


def main() -> None:
    print(X)


if __name__ == "__main__":
    main()
