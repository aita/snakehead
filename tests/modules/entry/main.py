"""A first module named main.py: its C++ namespace was `main`, at global scope where the entry
point's main function is, so the C++ did not compile; it is the C++ module snk_u_main, namespace
snk::snk_u_main. It imports steps.py."""
import steps


def main() -> None:
    print(steps.twice(21), steps.Step("é").label)


if __name__ == "__main__":
    main()
