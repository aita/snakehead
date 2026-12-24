# Tuples stored as Any are objects made anew: where they are made, and an import that makes them, allocate.
import names


def main() -> None:
    for i in range(5):
        print(names.named(i))


main()
