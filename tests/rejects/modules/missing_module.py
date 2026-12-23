# error: 2:8: import nowhere: only the standard modules Snakehead has (docs/stdlib.md) and host APIs (stubs in snakehead.build) can be imported, besides the program's own modules
import nowhere


def main() -> None:
    print(nowhere.f())


if __name__ == "__main__":
    main()
