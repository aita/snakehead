# error: 7:11: FrameSummary.end_lineno is not supported by Snakehead yet (SPEC.md 4.2)
import traceback


def main() -> None:
    f = traceback.FrameSummary("a.py", 1, "b")
    print(f.end_lineno)


if __name__ == "__main__":
    main()
