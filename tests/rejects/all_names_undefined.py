# error: 2:20: __all__ names helper, which is not defined
__all__ = ["main", "helper"]


def main() -> None:
    print(1)


if __name__ == "__main__":
    main()
