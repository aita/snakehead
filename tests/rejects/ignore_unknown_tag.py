# error: 3:57: there is no warning tag cpython-dif to ignore: the tags are cpython-diff, cpython-may-diff
def main() -> None:
    x: float = 2  # snakehead: ignore[cpython-may-diff, cpython-dif]
    print(x)


if __name__ == "__main__":
    main()
