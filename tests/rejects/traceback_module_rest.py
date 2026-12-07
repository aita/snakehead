# error: 6:5: traceback.print_stack is not supported by Snakehead yet (SPEC.md 4.2)
import traceback


def main() -> None:
    traceback.print_stack()


if __name__ == "__main__":
    main()
