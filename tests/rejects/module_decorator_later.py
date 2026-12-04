# error: 4:1: the class statement of K uses dataclass, which the import at line 8 binds only later
# CPython raises NameError when the class statement runs: dataclass is imported below
@dataclass
class K:
    x: int = 1


from dataclasses import dataclass  # noqa: E402


def main() -> None:
    print(K().x)


if __name__ == "__main__":
    main()
