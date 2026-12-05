"""Code a statement runs reading its own module's later name while no other module of the cycle is
running (PR 4b review): the checker's case, as without a cycle, so it compiles."""
import ol_b  # noqa: F401


def main() -> None:
    print("done")


if __name__ == "__main__":
    main()
