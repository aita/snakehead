# error: 6:11: StackSummary.format is not supported by Snakehead yet (SPEC.md 4.2): extract_tb gives a list[FrameSummary]; format_tb formats it
import traceback


def main() -> None:
    print(traceback.extract_tb(None).format())


if __name__ == "__main__":
    main()
