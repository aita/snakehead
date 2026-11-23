# error: 7:11: a host call that can re-enter script code must be a statement of its own
from host import Node, emit


def main() -> None:
    n = Node()
    print(emit(n))


if __name__ == "__main__":
    main()
