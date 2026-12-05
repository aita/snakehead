"""A program with a module named snakehead_impl."""

import snakehead_impl


def main() -> None:
    print(snakehead_impl.bump(1), snakehead_impl.bump(snakehead_impl.STEP))


if __name__ == "__main__":
    main()
