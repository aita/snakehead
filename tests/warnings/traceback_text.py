"""The traceback module's text (SPEC.md 8.1 item 4): a warning once per module, at its first
call that gives the text or the frames' files; tb_lineno gives none."""
import traceback


def main() -> None:
    try:
        raise ValueError("x")
    except ValueError as e:
        tb = e.__traceback__
        if tb is not None:
            print(tb.tb_lineno)
        print(len(traceback.format_exc()))
        print(len(traceback.format_exception(e)))


if __name__ == "__main__":
    main()
