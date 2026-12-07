# error: 7:11: comparing a FrameSummary with a tuple is not supported by Snakehead yet (SPEC.md 4.2): compare its attributes
import traceback


def main() -> None:
    f = traceback.FrameSummary("a.py", 1, "b")
    print(f == ("a.py", 1, "b", ""))


if __name__ == "__main__":
    main()
