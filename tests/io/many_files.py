"""More files opened and let go of than a process may have open (tests/io_test.py lowers the limit)."""


def first(path: str) -> str:
    f = open(path)
    return f.read(1)


def main() -> None:
    path = "many_files.txt"
    with open(path, "w") as f:
        f.write("text")
    print(sum(len(first(path)) for _ in range(2000)))


main()
