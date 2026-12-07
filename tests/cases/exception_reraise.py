"""A bare raise anywhere and sys.exception() (C2, SPEC.md 4.2): in a clause with or without a
name, in a function a handler calls, in a finally, and with nothing handled (RuntimeError); notes
(add_note, __notes__) and with_traceback()."""
import sys


def again() -> None:
    raise


def handled() -> str:
    e = sys.exception()
    return "nothing" if e is None else "handling " + repr(e)


class Note(Exception):
    pass


def main() -> None:
    try:
        try:
            raise KeyError("k")
        except KeyError:
            again()
    except KeyError as e:
        print("got", repr(e))
    try:
        again()
    except RuntimeError as e:
        print("RuntimeError:", e)
    try:
        try:
            raise ValueError("v")
        except ValueError:
            print(handled())
            raise
    except ValueError as e:
        print("again", e, handled())
    print(handled())
    try:
        raise KeyError("outer")
    except KeyError:
        try:
            raise ValueError("inner")
        except ValueError:
            print(handled())
        print(handled())
    try:
        try:
            raise KeyError("in flight")
        finally:
            print(handled())
    except KeyError:
        print(handled())
    try:
        try:
            raise IndexError("i")
        except (KeyError, IndexError) as e:
            e.add_note("re-raised")
            raise
    except LookupError as e:
        print(repr(e), e.__notes__)
    n = Note("with notes")
    try:
        print(n.__notes__)
    except AttributeError as a:
        print("AttributeError:", a)
    n.add_note("first")
    n.add_note("second")
    print(n.__notes__, len(n.__notes__))
    try:
        raise n.with_traceback(None)
    except Note as caught:
        print(caught is n, caught.__notes__)


main()
