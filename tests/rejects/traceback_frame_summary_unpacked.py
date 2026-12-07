# error: 7:5: unpacking a FrameSummary is not supported by Snakehead yet (SPEC.md 4.2): read its attributes
import traceback


def main() -> None:
    f = traceback.FrameSummary("a.py", 1, "b")
    filename, lineno, name, line = f
    print(filename, lineno, name, line)


if __name__ == "__main__":
    main()
