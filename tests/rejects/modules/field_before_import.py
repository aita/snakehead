# error: 7:1: the class statement of K uses consts, which the import at line 11 binds only later
from dataclasses import dataclass


# CPython raises NameError when the class statement runs: consts is imported below
@dataclass
class K:
    x: int = consts.C


from lib import consts  # noqa: E402


def main() -> None:
    print(K().x)


if __name__ == "__main__":
    main()
