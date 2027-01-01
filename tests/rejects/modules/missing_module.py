# error: 2:8: import nowhere: there is no such module: neither a standard one Snakehead has (docs/stdlib.md), nor a host API (stubs in snakehead.toml), nor one of the program's own
import nowhere


def main() -> None:
    print(nowhere.f())


if __name__ == "__main__":
    main()
