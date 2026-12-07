# error: 9:11: e is unbound here: an except clause's `as` name is deleted at the end of the clause (CPython raises NameError); assign it to another variable inside the clause
def main() -> None:
    try:
        raise KeyError("k")
    except KeyError as e:
        print(e)
    # SPEC.md 4.2: the name is unbound after the clause; CPython raises NameError when this
    # line runs
    print(e)


main()
