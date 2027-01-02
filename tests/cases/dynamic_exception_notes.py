# snakehead: mode=python
"""An exception's notes read and added by dynamic code."""


def notes(e):
    return getattr(e, "__notes__", None), hasattr(e, "__notes__")


def note(e, text):
    if hasattr(e, "add_note"):
        e.add_note(text)
    return e


class Own(Exception):
    pass


def main():
    for e in (ValueError("a"), Own("b"), OSError(2, "c")):
        print(notes(e))
        note(e, "n1")
        print(notes(e))
        note(e, "n2")
        print(e.__notes__, len(e.__notes__), "n2" in e.__notes__, [n.upper() for n in e.__notes__])
    try:
        note(KeyError("k"), 5)
    except TypeError as e:
        print(e)
    try:
        notes(ValueError())[0].x
    except AttributeError as e:
        print(e)


if __name__ == "__main__":
    main()
