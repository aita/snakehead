# error: 4:8: self_import imports self_import, the program's first module, by its name: CPython would run that module a second time
# the first module importing itself: CPython would run it again as a module of that name (an
# imported module importing itself is a cycle of one, accepted: tests/cycles/selfimp)
import self_import


def main() -> None:
    print(self_import.__name__)


if __name__ == "__main__":
    main()
