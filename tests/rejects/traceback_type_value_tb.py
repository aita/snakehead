# error: 9:9: traceback.format_exception(type, value, tb) is not supported by Snakehead yet (SPEC.md 4.2): pass the exception alone
import traceback


def main() -> None:
    try:
        raise ValueError("x")
    except ValueError as e:
        traceback.format_exception(type(e), e, e.__traceback__)


if __name__ == "__main__":
    main()
